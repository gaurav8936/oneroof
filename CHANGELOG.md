# Changelog

## 2.2.6 — Crew, QA › Run, open-weight coding models, Resume for every agent

- **Needed by One Roof for iPhone and iPad 1.5.1.** This release carries the iPhone helper 0.24.0 (`bridge/install.sh`): Mac windows, nested session families and live activity on the iPhone, and the Crew the iPhone sends with a new session (ONR-214, ONR-154).
- **Crews from the iPhone.** The iPhone and iPad New Session has the Mac's Crew card (Solo, Reviewed, Reviewed + verified, Team), an Edit crew screen (companions by role and agent, rounds) and Subagents (Model or Manual with chosen helpers); One Roof on the Mac starts the session with that crew, worked out with the same plan as its own sheet (`session.new` takes `crew`, `companions`, `helpers`, `issue`; helper 0.23.2 passes them on and lists the companion roles). A session's menu on the iPhone opens its Crew and Agent tree, and the list groups a lead's Companions, Helpers and Subagents. iPhone 1.5.0 (ONR-153..158).
- **Any model as a companion or helper.** Companions and helpers can now be open-weight models (the Open-Weight list, run on OpenCode with your saved key) as well as subscription agents; every agent menu on the Crew screen is grouped Subscriptions · Open-weight. They run fenced: a companion reads the lead's work and writes only its own folders with read-only shell commands; a helper writes only its worktree (OpenCode's permission rules plus a macOS write fence). Hermes is an Operator, not a coding agent: it is no longer offered as a companion or helper and New Session lists it under **Operators**. Goose stays refused as a companion or helper, with the reason (ONR-131).
- **Three orchestration engines.** Settings › Permissions › Orchestration engine: **One Roof native** (the default, unchanged), **OpenAI Agents SDK** and **LangGraph**. The engine decides a session's review loop (start a round, pass, send findings back, ask you); the lead and reviewers stay the same visible sessions on every engine. A session keeps the engine it started on; the review pill and its popover name it and list its decisions. The two opt-in engines need the optional `oneroof-orch` runtime: without it a new session starts on native with a notice, and a failing runtime pauses that session's review instead of switching silently. The Phase 1 picker's "OpenAI SDK" was really the native engine and reads back as native (ONR-148, ONR-149).
- **`roof` works in every session.** The command agents use to start and manage helpers (`roof session delegate|run|wait|capture`) is now on every session's PATH; before, the instructions named a command no Mac had (ONR-121).
- **Schedule a session for later.** The `schedule-session` skill (any agent, at the start of a session or in the middle of one) writes a brief and asks One Roof for a NEW session that starts by itself at a clock time ("11pm", "23:00"): Claude as lead and a reviewer from another family by default. The row shows **Scheduled · 11:00 PM** (Board › Tonight too); the skill also writes a one-line script that wakes the Mac first. One Roof takes the request through the same folder the iPad uses (`session.schedule`, helper `bridge/macrequests.py`) (ONR-111).
- **No waiting, now in Settings › Permissions.** The "No waiting: trust and fences" switch moved from Seats & accounts to Permissions. When on, it answers "trust this folder?", starts companions and helpers inside their fences, and now also starts a lead left on Manual in Auto (Claude, Codex, Antigravity), so no agent stops to ask. Off by default (ONR-108, ONR-112).
- **Crew: companions check the work, subagents share it.** Every agent session has companions: a reviewer from another vendor by default, a second reviewer, and any other role on any coding agent. Rounds read "Ask me after N rounds on one change". Roles live in `agent-routing/companions.json`, so a new role needs no code (ONR-84, ONR-85, ONR-87).
- **A crew in one choice, the detail on its own screen.** New Session has one Crew card: Solo, Reviewed (default), Reviewed + verified or Team, and a one-line summary. **Edit crew…** opens the Crew screen: a row per companion (role, agent, remove), **Add reviewer**, **Add another role…** as cards, review rounds, and Subagents (ONR-87).
- **The crew starts with the lead.** Companions start on standby the moment the lead starts, visible under it in the session list, and take the first change in that same session; the review also finds the session's commits in any workspace repo (not only the folder it started in), and a crew with nothing to check yet says so in the Crew tab (ONR-115, ONR-116). Helpers started with `roof session run` now end with their lead, like companions (ONR-117).
- **Five more companion roles:** QA tester, Docs checker, Performance reviewer, UX & accessibility reviewer (after each change) and Wrap-up checker (at the end; recorded until the end hook lands).
- **Subagents you can cap.** *Model* (the agent's own helpers, unlimited) or *Manual*, where `roof session delegate` is the one way to start a helper (allowed agents, an enforced cap, Claude's own subagent tool off), and each helper is a child session (ONR-86).
- **The Crew tab** (was Subagents) shows the lead, "Subagents n of cap", "Change k · round r of N", and each companion with what it is doing and its latest verdict. Companion sessions are named by role ("Verifier · Kimi: …"), one row each (ONR-87).
- **View a finished session.** All sessions has **View** next to Resume: the session as it was, on its Crew tab; nothing starts (ONR-90).
- **QA › Run (⌘3).** A plan of scenarios tied to a project, initiative and issues runs as a **new session** in its own **QA** window; results come back to Run › Results, filtered by project, initiative, plan, area and verdict. Scenarios that click through the app are flagged before a run (ONR-89).
- **The review loop follows the work.** Commits in a worktree are reviewed, files that were already there never count, rounds are counted per change, and the loop keeps watching after a pass (ONR-83).
- **Open-weight coding models on Fireworks.** Ten cost/perf-lab models that passed a coding check on OpenCode and Goose (GLM-5.3, Kimi K3, MiniMax M3.1 Flash, Nemotron Lightning 3.5, HY4 Flash, Inkling 2 Small, Muse Spark Open, …); models that failed or have no open weights are listed as left out, with the reason. OpenCode and Goose sessions start again from the bundled kit (ONR-78, ONR-79).
- **A missing key or sign-in says so, where you are.** "Fireworks key missing · Add Fireworks key…" on the route (saved owner-only, protected at every launch) and "Codex2 is not signed in · Sign in…" on the seat (ONR-82).
- **The iPad can act on the Mac's sessions.** With One Roof open on the Mac (and its helper 0.23.0), the iPad can go on with the verdicts in hand or stop a session's reviews, rename a session, toggle its stickers, attach a Linear issue, start a session with an adversarial review and helpers, and plan and start agentless work. The app takes each request from its `phone-requests` folder and does it with the same code as its own buttons; nothing happens while it is closed (ONR-98).
- **Resume for every agent.** Codex, Kimi, Antigravity and Gemini rows resume their own conversation (found by folder, start time and account); hosted OpenCode/Goose say why they start fresh (ONR-80).
- **All session data is kept, nothing ages out.** Every Claude account One Roof starts keeps its conversations forever (`cleanupPeriodDays` = 36500, merged into its settings.json; other keys kept, a larger value never lowered), so Claude no longer deletes transcripts after 30 days and old sessions can still be resumed. History keeps every moment (was 30 days), and Trace keeps spans and metrics forever (was 14 days). A shorter limit is now an explicit opt-in in Settings; a span limit you had changed from 14 stays (ONR-101).

- **Closing a session closes the sessions it started.** Close or Delete on a coder session now stops its review loop and ends its reviewer and helper sessions too; the confirm dialog names them. The automatic idle rules never do this (ONR-47).
- **Reviews fold away.** A session's review sessions fold to one line in the session list ("Reviews · 2 sessions · round 2/3 · FINDINGS"), and each review round is one line in the review popover until you open it (ONR-45).
- **Two reviewers at once.** New Session's review loop now runs two reviewers from different vendors at the same time by default; a round passes only when both pass, and findings both raised are named first (ONR-48).
- **The same reviewer goes back and forth.** Each round goes to the reviewer already on the task; a new reviewer session opens only for a stated reason (first round, reviewer ended, different reviewer, 3 rounds done, the same findings twice, or "Fresh reviewer next round"), shown on the round (ONR-44).
- **Agent Analysis.** An Agents tab beside the Viewer shows who started whom (primary, helpers, reviewers) and a timeline of what passed between them (ONR-46).

## 2.2.5 — Open-weight sessions that start, Hermes errands, and several Linear workspaces

- **Open-weight models start reliably from New Session.** The picker only offers models that are ready (no stale price or missing key), an agent's first message now starts by itself once the agent is ready (Codex readiness, bracketed paste), and the orchestrator popover counts helper sessions correctly (ONR-19).
- **Adversarial review loop fixes.** The review baseline, content fingerprint and round handling no longer re-review unchanged work (ONR-19).
- **Hermes as a One Roof session (preview).** Hermes runs errands as a normal session behind a capped model gateway, with typed Inbox cards for its permission requests and Shell cards in place of hand-off scripts (ONR-14, ONR-15, ONR-16, ONR-20).
- **Several Linear workspaces.** Settings › Linear, Projects and New Session work across more than one Linear workspace (VLN-103).

## 2.2.4 — Unified Build canvases, Use Cases Hub, Model-First sessions, and orchestrated adversarial review

- **Unified zoom, bounding boxes, and Figma marquee selection on every Build canvas.** Intake › Build and Agents › Build now run on `WorkbenchCanvas` alongside Factory, Evals, Train, Ship, and Emulator (`70/70` live Build screen principle inventory PASS): plain mouse-wheel zoom without ⌘, editable `%`, centered Fit/100%, draggable outer and section frames, marquee multi-select and group move, inline Factory › Designer toolbar at 1440 pt, Blueprint Capabilities overlay + legend everywhere, and right inspectors collapsed by default (LAB-3121, LAB-3129, LAB-3130, LAB-3131).
- **Up to 46× faster Build screen opens.** Async non-blocking Build loading, batched `GridLayer` rendering, and cached reading-order layout cut Evals › Build open from 4,438 ms to 96 ms, Emulator › Map from 1,190 ms to 81 ms, and QA › Rig from 232 ms to <10 ms (LAB-3129).
- **Use Cases Hub and consistent `Use Case` terminology.** Renamed left-rail `Projects` (above `BUILD`) to `Use Cases`, combining Your Use Cases + Templates & Reference + 9-stage Build & Run pipeline jump cards with a `Projects & Admin` tab holding the full Linear roadmap view; standardized `System` → `Use Case` across the toolbar and `+ New Use Case…` wizard with First Draft auto-Fit (LAB-3132).
- **Model-First New Session + `Evals › Models` cost intelligence + Gemini opt-in.** New Session cleanly separates Closed-Weight Subscriptions (with multi-seat pills grouped under each lab) from Verified Open-Weight Models (`GLM-5.3-Flash`, `DeepSeek V4.1 Flash`, `Qwen3-Coder-Next`, `Devstral 2`, `Kimi K2.7 Code`, `MiniMax M3`, `gpt-oss-120b`), links directly to `Evals › Models` with 1-click session launch, displays active open-weight models on `OC`/`GS` in the bottom dock, and turns legacy Gemini CLI off by default behind Settings › Agents (LAB-3134).
- **Auto-routed sessions, Agents-as-Tools delegation, and closed-loop adversarial review.** New Session opens on `Auto (Best Fit)` (preserving the *Where Are We* / Team / Project / Issue / Done-when flow), lets the Lead Planner delegate across up to 0/2/3/5 worktree-isolated coding models with a subscription-first billing guard, and automatically orchestrates a bounded (`≤ 3` rounds) cross-family read-only adversarial review loop (`Deliver → Review → Fix → Re-verify`) surfaced in a live session tab-bar pill and popover (LAB-3139).
- **Opaque non-compressing rail `USAGE` overlay and visible session rename cursor.** Expanding the left-rail `USAGE` card now draws a solid opaque overlay upward over a dimmed rail without shifting or shrinking rail icons; inline and dialog session rename fields now show a guaranteed visible insertion cursor (LAB-3133, LAB-3134).
- **Three-lane dev release workflow (`Upgrade ≠ Test ≠ Publish`).** Local `dev.N` installs via `oneroof-upgrade.sh`, background tree verification via `oneroof-test-tree.sh`, and owner-triggered public releases via `oneroof-publish.sh` (LAB-3118, LAB-3119, LAB-3120).

## 2.2.3 — Columns you can drag wider, zoom that keeps blocks whole, one usage card

- **Drag a column's edge to resize it.** The palette and the inspector of every Build place (Agents, Intake, Evals, Train, Ship, Emulator) and of Factory › Designer, the Tools catalog, the Experiments list, the Inbox list and the Loops details panel were fixed widths; drag the line beside them (the pointer turns into ↔), double-click it for the usual width. Each width is kept (LAB-3097, LAB-3098, LAB-3099, LAB-3100, LAB-3101).
- **Zoomed-in blocks are whole again.** In 2.2.2, a chart canvas zoomed past 100 % (pinch, ⌘-scroll, ⌘=) drew each block only inside its 100 % box, so at 200 % you saw a quarter of every block. Blocks now draw whole and stay sharp (LAB-3102).
- **⌘= and ⌘− zoom the Designer at every window width.** At usual widths the Designer's toolbar folds zoom into View ▾, where the keys did nothing; ⇧⌘L (Tidy) and ⌥⌘P (Present) are back too (LAB-3104).
- **One usage card.** Opening the rail's usage card now grows that card upward in place to every seat with its 5-hour and weekly windows; the places above get shorter and scroll. Before, a second "Agent use" card opened over the places and the numbers showed twice (LAB-3051).
- **Crisper session rows.** Sticker pills (Important, Shipped) are 11 pt instead of 13 pt; project codes are drawn on a firm outline; an exited session's stickers stay readable instead of fading to grey (LAB-3085).
- **Experiments: the frontier chart's model names no longer sit on each other** (LAB-3103).
- **Ship › Targets: publish over HTTP and the Atlas admin.** A new `http-upload` target kind publishes a package to a named workspace; Ship › Targets gains the Atlas admin (workspace → target → lab template → deploy) and `roof ship atlas` (LAB-3082, LAB-3083, LAB-3096).
- **Tests that perform the gestures.** A self-test gesture harness sends real press-drag-release, two-finger scroll, pinch and key-chord events and checks what they did; `journeys/ui-gestures.txt` (15 journeys) runs in the release gate's functional suite (LAB-3094).

## 2.2.2 — Evals opens again; charts zoom and frames move

- **Evals no longer hangs.** With a project whose golden sets did not include the default `dockets` set, Evals › Golden set builder rebuilt its model on every redraw and the window spun at 100 % CPU. The builder now opens the project's first set when the chosen one is missing, and the set list is read once per project, not on every redraw.
- **Zoom in and out on every chart canvas.** − and + (⌘− and ⌘=) beside Fit and 100 % on the workbench toolbar and on every build place's canvas (Evals, Train, Ship, Emulator), with the current zoom shown.
- **Frames move.** Dragging inside a frame (a zone, lane, pattern or budget box) moves it with every block in it, as one undo step; ⌥-drag still draws a selection box there.
- **Sharp charts at every zoom.** Chart blocks were drawn at 100 % and then scaled, so their text and outlines went soft at any other zoom (worst on a non-Retina display); they are now drawn as vectors at their final size. Fit also no longer zooms past 100 %.
- **Readable small labels.** The rail's group headings (WORK · BUILD · RUN · SANDBOX) and the agent-use card's labels go from 8 pt light grey to 10 pt (9.5 pt on the card) in a darker grey, so they stay sharp on a 1× display.

## 2.2.1 — The four desks in the app, and the router Ship carries

- **The release check is clean again:** the kit is found by scanning the workspace, no fixed paths; the iPad pairing script uses `$HOME` (LAB-3072).

- **The Vendor renewals desk ships in the app.** All four desks of the guide are now in One Roof: Documents → record and Rule change → action from the Acme 2015 reference, and the Vendor renewals and Proposal desk examples, listed read-only under DESIGNING (Copy to a new project makes one yours). Vendor renewals runs in Agents › Architecture and Factory › Agent run on the emulator, with seeded adjudicator cases; the package check refuses a bundle without either desk (LAB-3071).
- **`roof train router <project> <run>...`: Train › Router headless.** Router v0 from scored experiment runs (validity gate, Wilson LCB, cost), examined against always-cheapest, always-strongest, the incumbent and the oracle; writes `train/registry/router.json` + `router-exam.json` (LAB-3008, LAB-3044).
- **Ship packages the router as JSON and the evidence it was judged on.** `router_model: train/registry/router.json` (was `router.joblib`), summarised in package.json; `evidence: {name: path}` copies the experiment summary, the router exam and the QA report into `evidence/` (LAB-3044, LAB-3019).
- **Proposal desk: the per-step experiments and every code tool with a contract.** Four step experiments (plan, write-section, compose, critique × 5 models, frozen inputs, validity apart from quality, `experiments/steps/`); six tools with contracts, fixtures and recordings (price lookup, the contract checks, the renderer, HTML checks, playbook match, re-key); `tools/lab-evidence.py` (LAB-3004).
- **`oneroof-harness <project> tools-test [--record]`:** the Tools place's Tests tab headless (LAB-2963).

## 2.2.0 — The studio places: Experiments and the router, Tools and Connectors, Trace, Agent design, Work planner, Flashback, Ship targets

The studio places: Experiments and the router, Tools and Connectors, Observability (Trace), Agent design, work without picking an agent, and Home › Flashback.

- **Ship › Targets: deploy a studio project to a target.** `roof ship targets|package|deploy|rollback|status|history` and a generic GitOps + Argo CD target kind; the package carries playbooks, templates, policy and a content hash, and the gates run before a deploy (LAB-3019).

- **Observability: Trace › Traces, Cost and Settings.** One Roof records its own work, roofd's sessions and loop runs, and your Claude Code, Codex and Kimi sessions as traces (OpenTelemetry GenAI spans): a waterfall per trace, each turn's tokens and estimated cost, each tool call with its (redacted) arguments and result. Kept on this Mac 14 days; optional export to your own Langfuse (LAB-2993, LAB-2994, LAB-2995, LAB-2996).
- **Cost, errors, slow tools and quota burn** in Trace › Cost and on the Resources page, with alerts when a line is crossed (LAB-2997).
- **Redaction and Clear all:** keys, tokens, emails and your own patterns are taken out before anything is stored (LAB-2998).
- **The release gate records the Mac's state** (free disk, disk I/O, load, processes, Spotlight, swap) in env.json and shows it next to any regression (LAB-2999).
- **Home › Flashback: since yesterday.** Home opens with a "Since yesterday" card and a full Flashback page: what was done, shipped and learned in the last 24 h, and where the process drifted (docs folders outside the vocabulary, commits with no issue key, a release with no CHANGELOG entry …), every line linked to its session, commit, issue, loop run or file. A nightly `flashback-nightly` loop (05:00) builds it on this Mac from a session archive, the repos, loop runs, handoffs and gotchas; nothing leaves the Mac (LAB-2953–LAB-2960).
- **Agent design: who plans, who works, who decides.** Agents › Architecture shows each system's orchestrator,
  planner, worker subagents, adjudicators and gates, each with a typed contract checked on every step, and the live DAG
  (LAB-2966, LAB-2973).
- **Factory › Agent run.** Runs a system through the new DAG runner on the emulator (recorded stand-ins, no model calls):
  steps side by side, the writer fanned out per section, retries that climb L1 → L2 → L3, budgets, a timeline against
  serial, context packs with versions and a cache, a staged run folder, the adjudicator's decisions with evidence, and
  insights from every run's tool calls (LAB-2967–2972).
- **Work without picking an agent.** + New › Work… takes the work in your words; the work planner splits it into steps and gives each an agent, account and model with the reason (rules, quota left, what would go unused, its record); change any pick; Start is a dry run by default (LAB-2976, LAB-2978). Help: Work without picking an agent.
- **Agent and account registry + quota forecast.** Work planner › Quota lists every account on this Mac with its windows, when each runs out at the current pace or how much will go unused, its rules, models, record and cost (LAB-2974, LAB-2975).
- **Close sessions early.** Work planner › Lifecycle watches started work: closes a session when its done-when is reached or it stalls (asks first unless you allow it), hands off when a window is nearly spent, never answers a permission prompt (LAB-2977). Evaluation against your past picks: docs/reports/20261210_agentless-planner-vs-owner-picks.md (LAB-2979).
- **Experiments (SANDBOX, ⌃⌘M).** Open an experiment file, Plan (grid, live prices, budget cap), Run with live progress, then the requests × models matrix (pass rate and cost per cell, invalid outputs apart from fails), each model's totals and the quality-per-cost frontier; Export for Train (LAB-3007).
- **Trials is now QA.** Same place, key (⌃⌘X), data and folder; `roof qa` joins `roof trials` and `roof scenarios`, and a shortcut set on Open Trials carries to Open QA (LAB-3007).
- **Train › Router.** A per-step router trained from experiment runs (eligible/canary, Wilson lower bound, cost, latency; the incumbent at cold start), examined against always-cheapest, always-strongest, the fixed rule and the oracle with regret, one request kind held out at a time; a fitness record of every state move (LAB-3008).
- **Model router block (Factory).** Picks the model at run time from Train's router, falls back to the incumbent, escalates when the check fails, and logs every decision as its step; in the palette's Patterns (LAB-3009).
- **`roof experiment`: invalid apart from fail.** New `one_of` and `equals_field` checks, `validity:` on any check, `incumbent:` on a model, and a `matrix` in summary.json (LAB-3008).
- **Tools place (BUILD, ⌃⌘L).** A catalog of every tool a system can call: built in, the project's, imported MCP servers and connector actions. It shows contracts, Used by and Try a call (safe tools run on click; writes and outside calls need a confirm) (LAB-2980, LAB-2982).
- **Tool contracts** (`tools/<id>.yaml`, `oneroof:tools@1`): schema in and out, side effects, data classes, permissions, cost, latency, tier and version, checked as T1–T3 (LAB-2981).
- **Tool tests:** fixtures per tool, conformance against the contract, and recordings the emulator replays (never an invented answer) (LAB-2983).
- **Human tools** (ask, confirm, choose, form, preview), and a conversation design replayed with recorded user turns: the renewals desk's Renew by chat (LAB-2984).
- **MCP import:** read-only discovery (initialize and tools/list) of the servers this Mac's agents know, imported into the catalog with their schemas. An example server ships in `examples/mcp-servers` (LAB-2985).
- **Factory blocks pick their tool from the catalog** (`tool: <id>`). Old typed commands keep working as aliases (LAB-2986).
- **Settings › Connectors:** add, authorise, test, health, scopes and where each connection may be used. Secrets are references only (Keychain, gh, Settings › Linear). The starter set covers Gmail, Calendar, Drive, Slack, Linear, GitHub, Postgres, SQLite and HTTP (LAB-2987–LAB-2990).
- **Connector actions are tools,** recorded for the emulator, and Ship › Connectors names a Settings connection (no duplicate credentials) (LAB-2991, LAB-2992).

## 2.1.9 — Usage card, + New menu, Proposal desk and experiments

- **Agent use stays in view.** The rail's seat usage is now a card pinned above Settings: the busiest seats at a glance,
  a dot when one passes its warning level, and a click for every seat with its 5-hour and weekly use. In a short window
  the places scroll behind it (LAB-3017).
- **+ New always opens its menu.** One click shows New Session, Terminal, Workspace, Objective, Work Item and System;
  ⌘N still starts a session directly (LAB-2950).
- **A fourth system shape: playbook → HTML.** New system can draft a proposal desk: a request and a playbook become a
  checked HTML proposal, with questions when facts are missing. Model steps declare their task type. A new example,
  Proposal desk, rehearses end to end on the emulator (LAB-3004).
- **Experiments from the command line.** `roof experiment` plans, runs, scores and summarises a request × model grid
  with live prices and a hard budget cap, and exports a dataset for training a router (LAB-3006).

## 2.1.8 — Session controls and Viewer

- **Mac.** Open a terminal URL or selected localhost address in the session's Viewer from the right-click menu.
- **iPhone and iPad (1.3.1).** Quit a session or leave it running, pinch to zoom the terminal up to 3×, and press and
  drag to select text. Open Viewer from the toolbar or from a terminal address.

## 2.1.7 — Agents drive sessions (staged 9 Dec 2026)

- **Agents open their own side sessions.** Inside a One Roof session an agent can run `roof session run --label web --
  npm run dev`, wait until it listens (`roof session wait web --for-port`), read it, type into it and end it. Sessions it
  starts show under its row. It may change only its own session and the ones it started; anything else is refused.
  `roof api` lists every command with an example. A new `oneroof-session` skill teaches agents all this (LAB-2920,
  LAB-2924, LAB-2925).
- **Exact status from programs that report it.** Codex, Antigravity and Kimi say what they are doing through the open
  Program Status Protocol (OSC 7501); One Roof now shows that state, with their own words and progress on the row,
  instead of guessing from the screen. A plain terminal running such a program gets a status too (LAB-2922).
- **Resume after a restart.** When the Mac restarts, One Roof offers the agents that were running: Claude and Codex
  continue the same conversation; a session that ran in Full comes back in Manual unless you keep Full (LAB-2921).
- **`roof events`.** What happens in your sessions as it happens: started, status, progress, ports, exits. Loops can start
  on `session.exited`, `session.blocked`, `session.done` and `session.port` (LAB-2923).
- **Sign-ins land in the Viewer.** Links a program opens by itself (`gh auth login --web`, a dev server) open in the
  session's Viewer; `oneroof://web?url=…` opens a page there (LAB-2926).
- **Keys.** ⇧⌘↑ / ⇧⌘↓ jump between shell prompts; ⌥⌘[ / ⌥⌘] go Back / Forward through the sessions you looked at. Each
  terminal keeps 32 MB of scrollback (was 8) (LAB-2927).
- **Your own ⌘K actions.** Executable scripts in `~/.config/oneroof/actions/` show in ⌘K and are typed into the session's
  run terminal for you to run (LAB-2928). Help: Agents drive sessions.

## 2.1.6 — Stickers you can actually set (9 Dec 2026)

- **One sticker per group.** Priority, Status and Kind each hold one sticker: picking one replaces the one there, and
  clicking the one that is on takes it off. A session that had several in a group goes down to the one you click.
  2.1.5 let picks pile up ("Priority: Important, Low, Parked") (LAB-2916).
- **Next works.** Choosing Next now sticks, shows on the row and sorts the session second in Active (LAB-2916).

## 2.1.5 — A sticker menu you can read (8 Dec 2026)

- **Stickers you can read.** 2.1.4 squeezed the stickers in the right-click menu into tiny specks. Stickers now sit in
  three submenus, Priority, Status and Kind, each sticker a full-size chip on its own line with a ring on the ones that
  are on; the submenu title says what is on ("Priority: Important"). The arrow, pause and tick inside Next, Low,
  Parked and Shipped now show instead of a plain dot (LAB-2895).

## 2.1.4 — Bolder session terminals, stickers v2, the Viewer (8 Dec 2026)

- **A session's terminals stand out.** A terminal opened from a session is now a bold accent tab, `↳ Shell 1`, with a
  terminal icon and a divider either side, instead of a faint `>_ 1`. The session row's chip matches (LAB-2881).
- **Stickers v2.** The right-click menu shows each sticker as it looks on the row, in three rows: Priority (Important,
  Next, the new Low, Parked; one at a time), Status (WIP, Blocked, Review, Shipped) and Kind (Bug, Idea, Research).
  Active sorts Important, Next, WIP, the rest, then Low. Review is now yellow and Idea cyan (LAB-2895).
- **The Viewer.** A Viewer tab next to Terminal, Files and Changes: a browser inside the session that finds the
  session's local servers and the links it printed. Web links in the terminal open there (⌥-click still opens your
  browser) (LAB-2889, LAB-2890).

## 2.1.3 — Terminals get their own place (7 Dec 2026)

- **Terminals leave the session list.** Plain terminals are no longer listed or counted as sessions. One opened on
  its own sits in a Terminals tray at the bottom of the list; when it exits, it disappears (LAB-2517).
- **A session's terminals are its tabs.** A terminal opened from a session (+ Terminal, Open terminal in repo, or a
  split) appears as a `>_ 1`, `>_ 2` tab next to the session's own Terminal tab, and the session row shows a `>_ N`
  chip. The iPhone app is unchanged (LAB-2517).

## 2.1.2 — New looks, steadier shared terminals, centred rail (7 Dec 2026)

- **Three new looks from the iPhone: Graphite, Lagoon and Indigo.** Peach Paper is retired; anyone using it moves to
  Graphite. Status pills, dots and code colours are brighter on the dark looks so they stay readable (LAB-2840).
- **The terminal size follows whoever is typing.** When a phone and the Mac watch one session, the size belongs to the
  device that typed last, so scrolling on the phone no longer squeezes the Mac's terminal (LAB-2841).
- **Learn › Writing shows blog series.** Agentic Engineering is a parent with its parts in order, as on the websites
  (LAB-2844).
- **The rail is tidier.** Group titles are centred, the trays are drawn without blurred shadows (2.1.1's resize and
  open stutter), and every tray fits the narrowest rail with both rounded edges showing (LAB-2843, LAB-2845).
- **Faster releases.** Mac CI runs once per tree and only on pull requests and develop/main; the release gate no
  longer repeats the tests CI already ran (LAB-2832).

## 2.1.1 — Fixes from the 2.1.0 release, and grouped rail (7 Dec 2026)

- **The rail's groups sit on shaded trays.** Work, Build, Run and Sandbox each sit on a rounded tray with a soft
  shadow, a little deeper in tint from group to group, in every look; the label sits in the tray's corner, so SANDBOX
  fits. Settings has its own small tray in place of the loose line above it (LAB-2838, LAB-2837).
- **Stopped persistent slots no longer starve other commands.** A stopped Trials slot left its pipe handlers firing at
  end of file, keeping GCD workers busy until one-shot commands (the local matcher) timed out. Handlers now clear at
  end of file and on stop; one-shot commands read their output on their own threads (LAB-2831).
- **The perf gate's text check is steady.** It reads roofd first whether or not the screen is locked; a failed text
  check is reported on its own and no longer skips the A/B; the baseline is the previous version's (LAB-2834).
- **Releases.** The Mac CI suite runs once per tree and skips site- and docs-only changes; Trials examples' leftovers
  tidied (LAB-2832, LAB-2822).

## 2.1.0 — Building with blocks, and Trials (6 Dec 2026)

A system is now built the way it is drawn: blocks on a canvas, wired by type, checked as you go, rehearsed before it
runs and tried against stories before it ships. Design notes: `docs/projects/lab-oneroof-studio-v2/` and
`docs/projects/lab-oneroof-trials/`.

- **The canvas and Build mode in every place.** Intake, Factory, Agents, Evals, Train and Ship each have Check | Build.
  Build is a canvas of blocks, ports and typed wires with frames and zones, a palette (Patterns, Models, Data and ends),
  ⌘K, keyboard wiring, Finder drops, multi-select, Tidy layout, a minimap, and Graph | YAML with one undo. Recipes keep
  their YAML (byte-identical round trip; format v3 with a port-type registry and stable wire ids). The Designer has
  block and wire inspectors; Intake gets a contract board and an input-gate strip; Agents an agent builder (six slots,
  model compare, permission tiles); Evals a golden-set builder and exam workbench; Train a training pipeline; Ship a
  package composer with two gates. (LAB-2518–2524, LAB-2582, LAB-2683)
- **Canvas checks as you type:** R0 and C1–C17 with fixes and Fix all safe, the cross-place checks X1–X12, a run bar
  with badges, and `oneroof-check` / `roof check` on the command line and in CI. (LAB-2520, LAB-2554)
- **Rehearse:** run a recipe by its wires on stand-in recordings: scenario chips, step or run all, the lit path,
  expected vs actual, fault marks, and Make this a scenario. `roof scenarios rehearse` shares the same core.
  (LAB-2522, LAB-2583, LAB-2540, LAB-2550)
- **In flight:** a live overlay of a running system (tokens, stage tiles, gate answers inline, the budget arc), and a
  Factory In flight tab. (LAB-2525)
- **The system map:** the emulator's read-only structure with editable slots and zones and a data-boundary overlay;
  double-click opens the Designer. (LAB-2525, LAB-2524)
- **New system:** six answers draw a first system graph with a reason on every block; Create project writes a complete
  folder that passes the checks, with draft trials from answer six. `roof new-system` does the same. (LAB-2526)
- **The SANDBOX rail and Trials** (flask, ⌃⌘X): try a system against written stories before it ships. Ten tabs: the
  rig workbench (sources, clock, the system, the cast, stand-ins that record writes), the Cast page with timing on a
  virtual clock, scenarios with probes, faults (wrong answer, poisoned document, person away, two at once), suites
  with a hold on Save as live, an impact planner (what a change touches, re-run, better / worse / changed / same),
  efficacy with Wilson intervals, coverage and fidelity, mixed and real modes (three real runs must agree), an
  on-save runner and stored runs replayed on the system map. Acme 2015 ships with 31 stories (45 with faults).
  (Trials M1–M3: LAB-2558, LAB-2692–2729, LAB-2567, LAB-2716, LAB-2768)
- **The F9–F15 group:** graph diff and history (Compare, git History, What changed), a versioned parts library and
  project-wide block search (⇧⌘K); the Team workbench, labelling queue and run replay; the Ship path (environments as
  zones, promotion wires with exam, package and trials gates, canary, rollback), secret and connector blocks, a model
  catalogue with a fallback ladder; Evals › Watch (drift, shadow, exam schedule), a capability overlay with projected
  cost, Harness hooks; import from a lab pipeline, a state graph or a crew, Draw this repo, copy and paste blocks as
  YAML, agent-type and port-type editors, presentation mode, block templates. (LAB-2630–2653, LAB-2671, LAB-2788,
  LAB-2798, LAB-2802)
- **Owner decisions of 5 December:** a time limit on real mode, the template-warrant stamp, Acme's owner signer, the
  every-item rule for 100% bars, intent fields traced from the request block, builder-crew Trials 6/6 (decision record
  D90–D97). A code block can now cut restricted fields out before hosted readers see them. (LAB-2805)
- **Matcher v2 retrained:** passes Acme's 0.70 conformance bar, held-out 34/34, the Ship-gate stand-in real run
  31/31. (LAB-2804)
- **A second example, `examples/vendor-renewals`:** a contract-renewals desk built from New system's six answers, with
  intake, a recipe, agents, a golden set, trials (12 stories, 3 faults) and a Ship path.
- **Fixes and leftovers folded in:** New system names, root and ids (LAB-2813–2815), floors in rules.json honoured
  (LAB-2816), trials impact sees command-block files (LAB-2817), rehearse --sample prefers a non-fault story (LAB-2818),
  hold --changed crosses by file (LAB-2809), checks accept built-in recipe forms and a ceiling of 0 (LAB-2820), two
  Acme answer keys corrected (LAB-2796); the scenario workbench (LAB-2562), cast import from Intake approval limits
  (LAB-2753), deploy smoke on a connected target with a contract check and canary compare (LAB-2574/2575/2577), a
  snapshot undo service (LAB-2591), Parts › Bump all users with a preview (LAB-2672), and the headless Trials runner
  (`oneroof-trials`, old name `oneroof-scenarios`) bundled in the app, so `roof trials` works without a checkout
  (LAB-2668).
- **Also in this release:** the Mac helper for One Roof for iPhone 1.1 (relay fallback, per-device keys, sealed
  alerts), the iPhone help and privacy pages, and the Agents-muted logo decision. (LAB-2807, LAB-2776, LAB-2789)

## 2.0.16 — The studio redesigned: design a system, run it on the emulator (4 Dec 2026)

One Roof now designs agent systems; a running runtime is a target, not the home screen. Design reference:
`docs/architecture/studio/07_design-reference.md`.

- **The Emulator** (new, under a line below Ship, with Learn). A whole agent system runs on this Mac: the open project
  (the **Acme 2015** reference when none is open) on its dataset, through the same endpoints a real runtime serves. The
  exact parts run for real (input gate, intent scoring, restrictions and controls, cutter and fingerprints, shortlist,
  guard, mapper, router, citation verifier); every model answers from a recording made in the lab, marked mock, and
  never invents an answer. Tabs: Overview, The system, The dataset, Endpoints and mocks, Run a case (every step with who
  decided it and its time), Capabilities. (LAB-2495, LAB-2496)
- **Acme 2015 ships with One Roof:** a small, frozen, read-only copy of Acme Lab with public and synthetic data only
  (1.8 MB): its contract, three crews, sixteen agents, golden sets, sample requests and the lab's recordings.
  **Copy to a new project** makes it yours. (LAB-2494)
- **Designing and Running on.** Every studio place's header names the project you design and the target it runs on:
  the emulator first, or a connected system. Capabilities proved on the emulator read **LIVE · EMULATOR**. (LAB-2497)
- **Every place in four levels**, like Evals: the stage's question with one picture of it and three questions; a tab
  per job; one item in full; the capability map by layer. Intake (one request, five steps; examples scored with the
  runtime's rule; Preview), Factory (builder and system crews side by side; work in flight), Agents (the record;
  definitions; models and plug-in slots), Train (the improvement loop), Ship (package → gate → staging → customer, and
  the way back). (LAB-2500)
- **Recipes v2:** stages, groups, a lead, transitions decided by code (the prose only explains), gates that pause a run
  for a person, the finish line and budgets; a library and editor checked as you type; the work-in-flight board with
  time in stage, rework, pass rate and the bottleneck; gates waiting on you in the Inbox. Old recipes keep working.
  (LAB-2499)
- **Plug-in slots:** switch a model role from its recording to a real model by command, hosted key or model file;
  refused for a role that sees restricted or confidential data. (LAB-2501)
- **New system:** + New › System… drafts a project from six questions and the reference's archetypes. (LAB-2502)
- **Exams on the emulator rehearse the promotion gate but never open it;** only real-mode results count. (D18)
- **Parked sticker:** keep a session alive but out of the way. Inside Active, sessions sort Now → Parked → Shipped
  under small headings; parked rows are dimmed. (LAB-2490)
- **Stickers on session rows are twice the size, in bold colours,** on their own line. (LAB-2491)
- **No DRAFT anywhere:** Evals is the full version. (LAB-2493)

## 2.0.15 — Design a system's intake contract, structured handoffs, and a live record with Kimi (3 Dec 2026)

- **Intake › Design a contract.** Write a system's intake contract (use cases with their recipe and channels; intents
  with their risk, decision, keywords and examples), starting from the connected system, a starter or a file. It is
  checked as you type (restricted and high-risk intents never route to agents; every system has a real
  `out_of_scope`), every example is tried against the runtime's own keyword rules, and **Export** writes the
  `use_cases.json` and `intents.json` the system reads. (LAB-2453)
- **Structured handoffs.** Each Factory role hands over with four headings (Did, Files, How to check, Left); a run's
  page names any role that left one out. (LAB-2429)
- **Agents: the record stays current.** One Roof reads new sessions every 30 minutes while it runs, so the Agents page
  is up to date without opening it, and **Kimi Code** sessions are in the record too (tokens, tool calls, how each
  turn ended). (LAB-2383, LAB-2388)
- **Learn sits under Ship.** Learn is the rail's last place, right under Ship, instead of pinned to the bottom; Settings
  stays alone at the foot. (LAB-2452)

## 2.0.14 — Every blueprint pattern runs: fan-out → merge, a run's own page, and Loops by category (3 Dec 2026)

- **Fan-out → merge runs.** The splitter writes the parts (what to do and which files, at most 12); each part gets its
  own worktree and worker, at most 3 at once; the merger merges the parts' branches into the run's worktree and the
  finish line checks the whole. With it, all five recipe patterns run. **Discard** removes the parts' worktrees too.
  (LAB-2427)
- **A run's page.** The arrow by a run in a recipe's list opens it: the team, rounds, every verdict, the finish line's
  output, how it ended and where the result went. (LAB-2430)
- **Loops Library by category:** loops are grouped by their first tag or name (Rentals, One Roof, Mac, Evals …), with a
  count per category. (LAB-2337)

## 2.0.13 — The studio: drive a connected agent system from every Build place, with the blueprint's 85 capabilities and their evidence (3 Dec 2026)

- **Connect a system.** Intake, Factory, Agents, Train and Ship (and Evals › System exams) connect to an agent system's
  runtime: Acme Lab on this Mac first, or any system by address and token. **Refresh** reads every endpoint; hover it
  for each call's time.
- **The blueprint's capabilities, with evidence.** Each place lists its stage's capabilities from *The Agent System
  Blueprint*, each tagged LIVE (proved on the system: an endpoint answered or a real answer has the field), ONE ROOF
  (One Roof provides it), UNPROVEN or MISSING (with the ticket that adds it). On Acme Lab: 77 of 85 provided. (LAB-2477–2482)
- **Intake:** try a request on any channel (the shape is checked first) and see the safety gate, intents and scores,
  the decision and its reason, the restrictions hit and the controls applied; switch use cases on or off; the
  customer's controls (stop switch, refinement); the audit log. (LAB-2477)
- **Factory:** the system's review queue (Approve, Correct, Reject, Escalate), its cases with every step and citation,
  its recipes; **Discard** rolls back a finished Factory run (its worktree and branch go; nothing was landed). (LAB-2478)
- **Agents:** agent definitions (One Roof's own and the system's), the model catalogue (closed, open-weight, classic,
  code) with the data each model may see, and the system's record per step. (LAB-2479)
- **Evals › System exams:** run a system's golden sets; every rate with its 95% interval and n; a gate passes only when
  every bar is met (a bar with no data fails); open a run for precision, recall, F1, calibration when there is a
  confidence, and the failures; synthetic and real runs are never pooled. (LAB-2480)
- **Train:** jobs from five templates with a budget and the data boundary (restricted data trains only where it
  lives), datasets versioned by content hash, a model registry with lineage, two runs side by side, what to label
  next, and the record exported with personal data scrubbed. (LAB-2481)
- **Ship:** the package manifest and its checks (pinned images, no secrets, configuration from env, exams, install),
  the promotion gate, deploys, and bundles kept by version so the previous one is one install away. (LAB-2482)

## 2.0.12 — The Factory runs a team of agents on a ticket, Agents keeps the record, and the rail in Work · Build · Run (3 Dec 2026)

- **Run a recipe on a task.** Factory › open a recipe › **Run on a task**: give a ticket or type an ask, what "done"
  means and the repo. One Roof makes a worktree for the run, turns the recipe into a plan with one step per role and
  opens it for you to approve; nothing starts before you do. The roles run as sessions and hand off to each other. The
  checker, tester and judge answer with a verdict (PASS or FAIL with reasons); no verdict counts as a fail. In maker →
  checker and loop until the check passes, a FAIL sends the work back with the reasons, up to the recipe's rounds. Then
  One Roof runs the finish line in the worktree; if it passes, the ticket moves to QA with the evidence. The branch is
  never pushed or merged for you. Four patterns run (pipeline, maker → checker, two answers → judge, loop until the
  check passes); fan-out → merge comes next. (LAB-2362)
- **Each recipe shows its runs:** status, rounds, time and why it ended, with its pass rate; **Stop** ends a run, and a
  run that uses up its minutes stops with a report. The built-in judge is now Claude (Sonnet). Factory is no longer
  marked Planned. (LAB-2362)
- **New and Edit a recipe.** Every recipe has **New from this**, and your own have **Edit**: a form over the recipe
  (name, pattern, each role's agent, model, job and whether it writes, the finish line, the budget). What stops it
  running shows as you type; **Save** writes your recipe file. (LAB-2417)
- **Agents keeps the record.** The Agents page reads the last 30 days of Claude Code and Codex sessions on this Mac,
  from every account, and makes one work record per session: agent, account, model, the kind of task (one of 11), the
  tickets it names, tokens per model, active time, your turns, and whether it ended on the agent's answer. The matrix
  shows kind of task × agent and model: the share finished, the share whose ticket reached QA, typical tokens and
  minutes, and **n** on every cell; under 5 records a cell says "not enough yet" and is never ranked. Only changed
  files are read again, and the records keep numbers and ids, never the transcript. (LAB-2361)
- **The rail in three groups.** WORK (Home, Inbox, Sessions, Projects) · BUILD (Intake, Factory, Agents, Evals, Train)
  · RUN (Loops, Trace, Resources, Ship), each with its label; Learn moves to the foot next to Settings. **Intake** is a
  new planned place (⌃⌘I): the contract with the customer. No shortcut moved. (LAB-2452)
- **Antigravity quota** shows in the seat bar from its CLI. A seat whose quota is unavailable shows a dash, with details
  on hover.
- A session started on the iPhone shows its name on the Mac, not its roofd id. (LAB-2443)
- The Sessions column's edge drags again. (LAB-2440)

## 2.0.11 — Your sessions on your iPhone: a second screen for every session, and New session finds shared projects (2 Dec 2026)

- **A second screen for a session.** roofd now lets a second screen watch a session next to the Mac's terminal: it gets
  the same live output, can type, and while it watches the session takes its size; the Mac's size comes back when it
  leaves. The Mac's own terminal is unchanged and still the only one that answers the program. This is what the One Roof
  iPhone app (in TestFlight) uses to show a session as a live terminal. Sessions started before this version show as
  text on the phone until they are restarted. (LAB-2405)
- **roof-bridge and the iPhone app** are in the repo (`bridge/`, `ios/`): a small bridge on your Mac, reachable from your
  own devices on your home Wi-Fi or Tailscale, and a Sessions-only iPhone app that pairs with it by QR code. Nothing
  goes through a server. (LAB-2356)
- **New session finds projects shared by several teams.** A project attached to more than one team now shows under every
  one of them in New session, not only under its first. (LAB-2364)

## 2.0.10 — The Inbox stops jumping: handled rows settle in place, and Done today keeps what you did (21 Nov 2026)

- **Handled rows stay where they were.** When you answer, approve or dismiss something, its row greys out in place and
  says what happened ("✓ Replied: ship it", "✓ Approved", "✓ Dismissed"). Nothing below it moves, and the panel stays on
  it with what you did until you press ↓. Rows that leave by themselves say why: "Answered in the terminal", "Session
  closed", "Expired after 7 days". Counts and the badge still drop at once. (LAB-2352)
- **Done today.** When you leave the Inbox, or after 10 minutes, settled rows fold into Done today at the bottom of the
  list: what you did today, newest first, with a one-line summary ("replied 2 · approved 1"). It opens in place and
  survives a restart; Decided keeps the full record. (LAB-2352)
- **"Sessions", not "Active sessions".** The Inbox's filter reads All · Sessions · Loops: it says where an item came from.
  "Active" now only appears on the Sessions page, where it means a session is still running. (LAB-2351)
- **The header says what your sessions are doing.** "3 sessions open, all idle" or "3 open · 1 working · 2 idle", instead
  of "3 other sessions working" for sessions that were idle. (LAB-2351)

## 2.0.9.1 — The Inbox, redone: one list for sessions and loops, red only when something waits on you (21 Nov 2026)

The first published build of 2.0.9 (2.0.9 itself stopped at the release gate), with two fixes on top:

- **The rail's edge runs top to bottom.** The line on the right of the rail now continues up through the bar behind
  the window buttons, across the window's colour stripe, instead of stopping at it. (LAB-2347)
- **Opening a page no longer pays for the Inbox badge.** The badge counts what is blocked on you without rebuilding the
  Inbox on every redraw; in 2.0.9 that made opening Learn about 50 % slower than 2.0.8. (LAB-2343)


The Inbox used to show every loop result as a red block of its own; on a real Mac that was 78 identical alarms for
about 15 decisions. It is now a list with the selected item in full beside it, and only what is blocked on you is red.

- **A list and a panel.** On the left, every item as one row: how soon it needs you (P0 blocked, P1 decide, P2 read),
  who sent it (a session, a plan, a loop) and a short title. On the right, the selected item in the dark console, answered
  in place as before: the agent's own options, the reply box, ↩, esc, 1–9. (LAB-2339, LAB-2340)
- **All · Active sessions · Loops.** A filter on top of the list (⌘1 · ⌘2 · ⌘3) with counts. The Inbox opens on Active
  sessions when a session is blocked on you. Sessions split into Waiting on you and Not waiting on you; loops are grouped
  by loop. (LAB-2339)
- **Red only when something is stopped.** A permission, a question menu, a plan, a loop round that asks and a loop that
  stopped are red. Proposals, reports, commits and file updates never are, however old. (LAB-2338)
- **Loop results in their own words.** A proposal shows its real title, its evidence, what approving changes and the
  rule behind it; a report shows its finding; commits show the gate, the push and the PR command Approve runs, the commits
  and the diff. (LAB-2341)
- **Repeats folded.** A loop that files the same thing every night is one row, "filed ×17"; one decision closes every
  copy. "Dismiss and stop re-filing" keeps later copies out of the Inbox. A report links to the proposal it is about.
  Reports and notes expire after 7 days. (LAB-2341)
- **Decide many at once.** Space, ⇧↑ ⇧↓ or Select all, then Approve N or Dismiss N. (LAB-2342)
- **Decided, for sessions and loops.** The same list and panel, with the same filter; loop decisions you made are in it
  too, and "Decided · N today" counts both. (LAB-2342)
- **One count.** The Inbox badge on the rail, the menu bar, the Dock and the status bar counts only what is blocked on
  you. The Loops badge no longer repeats the same items. A banner says when roofd is not running. (LAB-2343)

## 2.0.8 — Thirteen places on the rail, and the first Agent factory recipes (19 Nov 2026)

One Roof grows beyond a coding tool. The rail now holds every place it will have, in six groups, and the places that
are still being built say what they will do and where to go today.

- **Thirteen places in six groups.** Home · Inbox · Sessions · Projects | Agents · Factory | Loops · Trace · Resources |
  Evals · Train | Ship | Learn, with a thin line between the groups. (LAB-2332)
- **Planned places.** Agents, Factory, Train and Ship carry a grey PLANNED tag. Each opens a page with what it is for,
  what is coming, where the nearest thing lives today, and the tickets that build it. (LAB-2332)
- **Trace holds History.** History is now the first tab of Trace, next to X-ray and Cost (both planned). A window saved
  on History opens on Trace. Shortcuts: Trace ⌃⌘9, Agents ⌃⌘A, Factory ⌃⌘P, Train ⌃⌘R, Ship ⌃⌘S; the old ones stay.
- **More room on the rail.** The places spread out in a tall window and close up in a short one, so all 13 and
  Settings fit at 700 pt without scrolling; icons are a little larger. (LAB-2331)
- **All 13 in the toolbar row.** When the rail is hidden (the Sessions step), the toolbar shows every place as a small
  icon in the same groups; planned places are faded. (LAB-2332)
- **Agent factory recipes.** A recipe says which agents play which roles, how they work together (maker and checker,
  pipeline, fan out and merge, two answers and a judge, loop until a check passes), the check that proves the task is
  done, and the budget. Five come built in; your own are JSON files in the recipes folder. The Factory page lists them;
  running one waits for the orchestrator. (LAB-2329, LAB-2330)

## 2.0.7 — Sessions that really end, a Resources page that adds up, one set of status names (19 Nov 2026)

- **A loop's last round closes.** A loop run used to leave its final agent session open at its prompt; seven
  nightly sessions held about 3 GB. The last round now closes when the run ends, and roofd closes any loop round left
  idle for 2 hours. (LAB-2310)
- **No orphan sessions.** Relaunching One Roof no longer starts -2 and -3 copies of a session, and Remove and Delete
  forever close the session's shell too. Shells that no One Roof row claims are found every minute and listed under
  Other with a Close button. (LAB-2311)
- **Resources numbers add up.** Memory per app is what sits in RAM (swap is shown once, for the whole Mac), One Roof is
  counted once, Chrome is one row, and roofd shows its real processes. (LAB-2312)
- **Resources: the summary first.** Six tiles on top (sessions by state, One Roof, this Mac, swap, roofd, and anything
  that needs you), then every detail from before in sections that fold and remember how you left them. Swap turns
  amber above 4 GB, the same line Home uses. Leftover sessions have names, such as "Claude in ~/Projects". (LAB-2313)
- **One set of status names.** Projects and tickets use the same six: Backlog · Planned · In Progress · QA · Shipped ·
  Canceled. Each project row shows how many of its tickets are in QA, waiting for you. The old names (Todo, In Review,
  Done) still work. (LAB-2307, LAB-2318)

## 2.0.6 — Loops, made over: what needs you, what's running, is it worth it (6 Nov 2026)

Loops opens on its kinds as lanes and splits what the old page mixed together: what needs you, what is running and
when, whether it is worth it, and how each loop is set up. Every number comes from your own loops, the kit and the
outcome ledger.

- **Real state for every loop.** Loops run by the Agentic Engineering kit (`ae`, on launchd) used to show "Off" even
  while they ran every few minutes. One Roof now reads the kit's on/off and mode (live or trial) and names who runs each
  loop: the kit or One Roof. (LAB-2278)
- **By kind.** Watch · Check · Improve · Report · Other as lanes: the loops that are on, their last runs as a strip,
  last and next run, and what each kind needs from you (Review, Run now, Turn on, Set kind).
- **Missed runs show.** Each loop's schedule is turned into the runs it should have made; a night that didn't run is
  shown as missed, on the lanes, in This week and in Needs you.
- **Needs you, counted once.** One item per decision (a loop's commits are one PR), the same number on the rail, the
  landing, the Inbox and the page; items older than 7 days fold into Stale.
- **This week, Today, Tonight.** A day-by-day grid with runs, failures, trial runs, missed and still to come; a 24-hour
  clock with a now line; tonight's runs and scheduled sessions in one list.
- **Runs and reports.** One runs feed for both engines with time per run; a run opens its report as steps, findings
  and a one-line meaning.
- **One loop's page.** State, schedule, recent runs, what waits for you, and its actions, instead of the pop-out.
- **A round's question** shows the command, the worktree and why; Allow once and Deny are your answers. Always for this
  loop writes one exact allow rule into that loop's own agent settings, never a blanket one.
- **Library, New and Edit.** Every loop's definition with the same filter bar; Set kind for your own loops. A kit loop
  you turn on starts with trial (shadow) runs that only say what they would do; a One Roof loop is marked "trial" for
  its first 3 runs, which work on the loop's own branch.
- **Evals fills the window.** The Evals pages no longer stop at a fixed width. (LAB-2273)
- **No more Hugging Face password prompts from test copies.** Only One Roof running from /Applications reads the
  Hugging Face token; test and candidate copies never touch the Keychain. (LAB-2246, LAB-2251)

## 2.0.5.1 — The on-device model stays off unless you turn it on (6 Nov 2026)

- **No more 2 GB held in the background.** One Roof used to start its on-device model (llama-server, Qwen3 1.7B) the
  first time it sorted a task, and the model then kept about 2 GB of memory for as long as One Roof was open. It is now
  off by default, also if you used it before: captions, task sorting and session search use the built-in rules.
- **Turn it on in Settings › On-device model › Start on first use.** Turning it off again stops the model One Roof
  started. A llama-server you run yourself on 127.0.0.1:8749 is still used. (LAB-2275)

## 2.0.5 — Evals v3: two kinds of job, click a colour (5 Nov 2026)

Evals is still a draft (marked as one in the app). Nothing in 2.0.4's Evals was dropped: every feature has a new home, listed in
Evals › Lessons › Where everything went and `docs/evals-v3-coverage.md`.

- **Two kinds of job.** One-shot jobs are one prompt to a model (triage notes, grading, briefs): tested as the model alone.
  Agent jobs are Claude Code or Codex on our code with our setup: tested the way we use them. The old three layers are gone;
  the "agent out of the box" layer lives on as the clean (no rules) agent setup and as public agent benchmarks.
- **The launch view is the navigation.** No tab bar. "What can we trust to do our work?" shows the two kinds as sheets, each
  with its tasks, its loops, what it is made of, and one evidence bar split by where the evidence comes from: public tests
  (amber), our tests (blue), our loop runs (light blue). Click a colour to open its page. A breadcrumb and ⌘[ take you back;
  ⌃⌥0 is the launch view, ⌃⌥1–8 the pages.
- **Loops count as evidence.** Each loop sits with its kind of job by how it is built, never by its name: a loop with a prompt
  is one-shot, a One Roof loop that works in a worktree is an agent job, and loops with no model are listed apart and not
  judged. Their pages show real runs from the outcome ledger (last 30 days, finished, failed, dry); whether each run was good
  is not recorded yet, and the page says so.
- **Each page answers one question.** One-shot · Public tests ("Which models are worth trying?"), One-shot · Our tests,
  One-shot · Loop runs, Agent · Our tests (with the agent × model grid), Agent · Loop runs, and Public agent benchmarks, kept
  outside the agent bar because they never include our code or setup.
- **Set up a test** picks One-shot or Agent; agents run with our rules by default, or clean.
- **Real history** opens the commits behind "followed by a fix" (LAB-2254). All results and the export gain a Kind column; task
  cards show how each task has been tested. Two new lessons: one-shot vs agent jobs, and loop runs as evidence.
- **Buttons you can see** (LAB-2255): every way to another screen is a button or a tile with a chevron, never a small text link.
- **Fix: no Keychain password prompts** (LAB-2246, reopened). One Roof no longer reads your Hugging Face sign-in at launch or for
  ordinary engine calls, only for a test or question that needs a gated dataset; test builds never read it.

## 2.0.4 — Evals v2: your setup on your own work, three questions first (5 Nov 2026)

Evals is still a draft (marked as one in the app), and nothing outside Evals changed.

- **The thing under test is a setup** (LAB-2240). A setup is an agent, the model it runs on and, if you choose, your
  rules (CLAUDE.md, AGENTS.md). Every score now carries a stamp: the layer (a model on its own · an agent using a
  model · your full setup), the model that actually answered, the agent and its version, rules on or off with their
  hash, and the task version. Parts a run could not record say "not recorded" instead of guessing.
- **Agent and model are picked together** in Set up a test. Seat runs (Claude Code on C1, Codex on CX) now pass the
  chosen model to the CLI; "CLI default" is allowed and labelled. Rules are off by default (the agent sees no
  CLAUDE.md or AGENTS.md); rules on gives it the repo's current files, read-only. The sheet says what a test can tell
  you (for example 10 bugs × 1 try ≈ ±26 points) before it shows the cost.
- **Six tabs instead of seven:** Overview · Compare · Changes · Real history · Our tasks · Public benchmarks, with Set
  up a test and Lessons as sheets you can open from anywhere and one "Running" pill for the queue.
- **Overview** answers three questions from your own runs: which setup does our work best, did my last change help,
  what does real history say. "Can't tell yet" and "not recorded" are real answers, with what would settle them.
- **Compare** shows one square per bug for every setup on the same frozen bugs, with a blind-guess mark ("a blind
  guess gets 5"), the range in counts ("on new bugs, expect 5 to 9") and a paired verdict that never names a winner
  under 10 shared bugs. One test, bug by bug, puts what the answer named next to what the fix changed.
- **Changes** lists every change to your rules and skills from git (and vendor changes such as a new CLI version or
  default model) and pairs before/after tests only when the setups really match.
- **Real history** reads git: how many of each agent's commits were followed by a fix, rewritten or reverted.
  Sessions One Roof starts now tell git which agent they are (LAB-2241).
- **Our tasks** shows each task set in plain words ("Find the files a bug fix needs"), its versions, its blind-guess
  floor and how many new fixes the next version could add; the grader page keeps labelling, rubric, agreement and
  versions. Lessons gained "Where everything went", a map from every 2.0.3 Evals feature to its new home.
- **Fixes:** running Evals no longer writes Python cache files into the app (its signature stays valid, LAB-2219); a
  provider that stops answering now fails with its error instead of hanging (LAB-2236); a seat test waiting on
  unknown seat use expires after 6 hours, and an older one is shown as stuck instead of running; Cancel stops the
  agent's whole process group (LAB-2237); one Draft tag instead of two banners (LAB-2220); Public benchmarks shows
  your best score, or "no finished score", instead of a run count.
- **No more Keychain password prompts from test builds** (LAB-2246). One Roof reads your Hugging Face sign-in without
  asking macOS for your password; only pressing Test may ask.

## 2.0.3 — Ready for anyone: a safe first run, a setup guide, a readable Home (1 Nov 2026)

- **New users start every agent in Manual** (LAB-2169). On a new Mac each agent asks before it edits a file or runs a
  command until you choose Auto or Full in Settings › Permissions. If you used One Roof before, nothing changes: your
  agents keep the mode they had.
- **Setup never uses your home folder** (LAB-2167). If there is no `~/Projects`, Setup asks you to choose the folder
  that holds your code or press **Create ~/Projects**, and only then goes on. One Roof never lists your home folder's
  contents as repos, so macOS no longer asks about Desktop, Documents or Downloads. Labels name your real folder.
- **A setup guide in Help** (LAB-2141). Help › One Roof Help › Setup guide explains every setup step and every setting
  that changes what One Roof does: where it starts, what changes if you change it, and which choices act on their own,
  use your agent accounts, run on a schedule, go online or change another program's files.
- **Home's overnight timeline reads at a glance** (LAB-2198). The strip shows only dots (hover one for its name and
  time). Under it: **What went wrong** (each failure once), **What to do next** (up to three steps, with buttons) and
  **Ran fine** (repeats folded, such as "Cost watch ×12").
- **Projects without Linear** (LAB-2168) shows only the Connect Linear card, with no error above it.
- **Evals** (LAB-2170): the Draft banner is one calm line, the badge is blue instead of the "needs you" red, and two
  menu entries that only led to "coming later" are hidden.
- **Small fixes from a full visual check** (LAB-2139) of every place in Daylight, Graphite and Midnight at 1280, 1440
  and 1700 wide: Evals tabs no longer wrap at 1280, the selected filter chip is readable in dark looks, Home's memory
  headline agrees with Resources, and long names no longer run off the timeline or Resources.
- **Privacy** (LAB-2140, LAB-2164): the app and its bundled Agentic Engineering deck carry no build paths, personal
  names, e-mail addresses or private folder names, and the release check now fails if any appear. No keys or tokens
  were ever in the app or the repository.

## 2.0.1 — Walkthrough fixes: smooth History, a cleaner Inbox, performance budgets on every place (1 Nov 2026)

- **History scrolls smoothly** (LAB-2105). A hard fling deep into History froze for up to 1.1 s; now the longest pause
  is under 30 ms, and History opens in about 80 ms instead of 650. Only the lines on screen are built, dates are
  formatted once, sorting and filtering run in the background, and new moments wait until you stop scrolling.
- **Every place has a performance budget** (LAB-2115). The release gate now opens every place, flings its list down
  and back and opens it again on a copy of a real profile; a place that is slower than its budget stops the release.
- **The Inbox shows only what is current** (LAB-2110, LAB-2082). Two tabs: **Inbox** and **Decided** (what you
  answered, newest first, 50 at a time, searchable, each with Open conversation). The Action log is gone: View ›
  Decided (⇧⌘I) opens Decided, and the always-allow rules moved to Settings › Permissions.
- **Tell sessions apart at a glance** (LAB-2109, LAB-2107). Each Inbox block has a coloured session card: its name,
  what it is about, agent and account, window, folder and age. Each session keeps one colour everywhere: its Inbox
  card and block edge, its Decided rows and its History card, where every row also names its session.
- **Critical asks stand out** (LAB-2112). When an agent is blocked until you act (a permission prompt, a menu, a plan,
  a stopped loop, a halted run), its block gets a bold red border and "Needs your decision" and sorts first; the rail
  badge turns red only then. A finished turn that only keeps the conversation going stays calm.
- **History shows what you answered** (LAB-2106). A reply you typed in the agent's own terminal is recorded in your
  words, and every History card and answer has Open conversation ↗ (a closed session shows its moments in History).
- **No more screen furniture as moments** (LAB-2108). Claude Code's subagent panel, "esc to interrupt", "Back to
  bottom" and repeated Finished or Done lines no longer appear in History or the Inbox.
- **History moved to the bottom of the rail** (LAB-2114), below Evals; it keeps ⌃⌘9.
- **Projects** (LAB-2101, LAB-2103, LAB-2102). A completed project opens with its done tickets shown, and Show done is
  always there. Projects re-reads Linear when it opens, every 5 minutes while visible and on ↻, and says when it last
  did. A new **Settings › Linear** pane connects and tests your key, shows the recommended setup and lets you map your
  own state and label names; nothing from a tracker is ever bundled with the app.
- **Loops** (LAB-2099, LAB-2100). A loop's journal links open the report. Loops that need setup (fleet sweep, site
  prober, visual diff, cost watch, security audit) say "not configured" instead of pass, with what is missing.

- **Home is a morning front page** (LAB-2098). Built from your own data: what needs you, the lead finding and side
  stories, what to decide now, and an overnight river of sessions, loops, releases and asks. All windows and Subagents
  are one switch away, unchanged. It opens faster than the old Home (about 60 ms).
- **Evals says where its data comes from** (LAB-2117). Every benchmark shows its source and licence; gated Hugging Face
  sets (HLE, GAIA, LiveCodeBench Pro, XSTest) stay locked until you sign in with your own account in Settings › Evals
  and accept their terms. One Roof never ships a dataset or a token. Evals is still a draft.
- **Evals › How to** (LAB-2113): a first tab that walks through what Evals is for and how to use each part.
- **AI voices are labelled** (LAB-2116). Every narrated player says "Narration: AI-generated voice (OpenAI
  text-to-speech)".
- **Papers** (LAB-2059): the timeline from the Learn hub now keeps an even month axis with a sticky ruler, zooms and
  scrolls, and has a Full view.

## 2.0.0 — The owner's review: Inbox, History, Projects, Resources, Loops and a redesigned Evals (draft) (1 Nov 2026)

- **Evals is a draft, coming soon** (LAB-2072). The Evals place carries a Draft tag on the rail, "Evals · Draft" in the
  menu and palette, and a "Draft · coming soon" banner on every tab and the run sheet: it is being redesigned, what you
  see may change, and results are for trying out only. Shortcuts set on Evals carry over.
- **Readable everywhere** (LAB-2071). One contrast pass on the shared colours of every theme (Daylight, Graphite,
  Midnight and the pastels): small grey text now reads at 4.5:1 or more, card and control edges at 3:1, and hairlines
  you can see. Each page below then fixed what was left.
- **Places say what they hold** (LAB-2039, LAB-2040, LAB-2049). Machine is now **Resources**, Work is now **Projects**,
  and the button at the foot of the rail is **Settings** with a gear (it was Look; the one-click looks are in
  Settings › Appearance). Shortcuts set under the old names keep working.
- **Seats you can read** (LAB-2041). The seat list on the rail shows each agent's mark as large as the place icons, its
  use in words and a bar you can see, with a tooltip each.
- **Learn: Papers and Start here** (LAB-2057, LAB-2058, LAB-2059). Learn gets a Papers tab: 50 papers that shaped
  agents, on a timeline that grows from Foundations, every one narrated. The four bands, fifteen tracks and seven
  building blocks open the Learn home as Start here; the Radio plays the four bands only.

- **Needs you is now the Inbox** (LAB-2042, LAB-2043). One column of dark, terminal-style blocks, one per session that
  needs you, newest at the top, each answered in place: every option the prompt shows (1–9 and Return press them), a
  multi-line reply with pasted, dropped or attached images (the agent gets their paths), Set aside and Close session for
  a finished turn, plans and loop items in their own blocks, Decided at the foot, Open session ↗ (⌘↩). Sessions with
  nothing for you are hidden and counted ("5 other sessions working"). The name is Inbox in the rail (a tray icon that
  fills when something waits), the View menu (⌘I, ⌃⌘2), the dock pill, the menu bar and help; shortcuts you set under
  Needs You or Decisions carry over. A session's state is still called Needs you.
- **Scroll is now History** (LAB-2044, LAB-2045, LAB-2046). Its own place right under the Inbox on the rail (⌃⌘9, View ›
  History; the other places keep ⌃⌘1–8): the read-only record of every session's important moments, newest first, with
  no Reply, Open or answer buttons (an open ask says "Waiting in the Inbox"). Every line has its date and time under day
  headings; each kind has its own colour, glyph and word (errors red and tinted, asks with a blue bar, your answers as
  their own indented rows, handovers as dividers), each session's run of moments is its own card, all at 4.5:1 in
  Daylight, Graphite and Midnight. Search, sort and filters by session, agent, kind and date range, with chips; new
  handover kinds (session started and closed, handoff written, release started and finished); closed and deleted
  sessions keep their moments and names; kept 30 days (was 7); a "N new ↑" pill. Single · Grid · Wall arrange
  terminals only; a window saved with Scroll opens as Single, and a shortcut set on Scroll moves to History.
- **The Action log** (LAB-2047, LAB-2048). Pinned in the Inbox header ("Action log · 555 decided today · 74 rules ›",
  View › Action Log, Search). Two tabs instead of two side-by-side cards: **Decisions**, one list newest first with date
  and time, session, ask and answer, search and date range, session and answer filters, and a click opens the whole ask
  with the options it showed and the one you chose (stored from 2.0.0 on; decisions are kept for good); **Rules**, where
  the only remove lives, worded "Stop noting this rule", with Undo.
- **Projects shows teams and their projects, filtered by status** (LAB-2050). Each team is a header with its name and
  count (`▾ LAB · Labs   4`) that folds and unfolds (⌥-click: every team; folds are remembered). Status chips in the All
  sessions style: Backlog · Planned · In progress · In review · Completed · Canceled, each with its count, several at
  once, opening on In progress + In review with every team unfolded, and Reset. In review is worked out from the tickets
  (In Progress in Linear, open tickets In Review, none In Progress). Projects read title first, code and status under
  it, never cut mid-word; the filter matches code and title (⌘F); ↑ ↓ ← → and Return move, fold and open. The pill says
  Completed, never Shipped. Show shipped is gone: the Completed and Canceled chips do its job.
- **A project page shows the project only** (LAB-2051): its header, then the roadmap. Sessions stay in Sessions and All
  sessions. A ticket's state pill now keeps its colour in Graphite and Midnight (its dark text had vanished there).
- **Evals is redesigned around your own work** (LAB-2061, stages 1 to 3; still marked Draft · coming soon). Six
  tabs: **Overview · Your evals · Explore · Run · Results · Learn** (⌃⌥1–6), opening on Overview, with the Draft banner
  on every tab and drill-down, the busy and error lines and the install card as before, and a subtitle that counts
  benchmarks, your evals, judges and finished runs (the same benchmark count as Explore's list).
- **Evals › Learn** (LAB-2070): 16 lessons in six groups (Start, Reading a score, How answers are marked, Agents vs
  models, Your own evals, Reading leaderboards) with ticks you keep; each has its text (1.9.37's explanations word for
  word, plus new lessons on exact match, your labels, golden sets, frozen versions and saturation), a Try it you can
  play with at no cost (the 95 % range explorer gives the engine's own Wilson range), this Mac's runs as examples
  (each opens), where the number shows up in Evals, and Next. Your first eval, free keeps 1.9.37's steps and buttons,
  now ticked from what you really did, with Continue: step N.
- **Every number in Evals explains itself** (LAB-2070): hover a score, range, n, ± points, pass@k, cost, dollars per
  right answer, floor, chance, headroom, judge agreement or compare verdict for a card in words with Lesson ›;
  right-click for the same; Explore's Why › and a question's Lesson line open the right lesson.
- **Seat runs never go on with unknown seat use** (M9 QA): a seat whose use is unknown or stale makes the run wait
  ("seat use unknown") before each case until the use is known and under 90 %, or you press Run anyway on that run
  (recorded in it; `roof eval run-anyway`). Claude Code answers in restricted mode with every hook off and reads of
  secrets folders denied; Codex runs without your config, hooks or plugins (it can still read outside the case folder,
  and Run says so). Case worktrees moved to the temp folder.
- **Compare calls no winner on fewer than 10 shared questions** (M9 QA): "Can't tell them apart yet — too few shared
  questions (n)", in Results, Overview's changes and the 1.9.37 Compare.
  Settings › General › Redesigned Evals (on) switches back to the 1.9.37 Evals.
- **Evals › Overview** (LAB-2062): a scorecard per eval of yours, agents first, then models, models on this Mac and the
  free baseline, each with its score, 95 % range, the no-model floor as a dashed line, cost (seat for agents), dollars
  per right answer and its run; what changed between each contestant's last two runs, in words (inside the noise or a
  real change, from the paired comparison); what is running; and one suggested next eval. A new profile shows the free
  first eval and no numbers.
- **Evals › Explore** (LAB-2063): shelves (Start here, Your evals, Agent tasks, Judges), what it tests, graded by, No
  Docker needed and I've run it; each benchmark says what it is made of. A benchmark's page has Anatomy (questions,
  answer, graded by, chance, headroom, how one question is scored, this Mac's runs with a warning under 30 questions,
  what it teaches and what to watch, needs, the cost of 50 questions, the paper), Questions, Scores and Your runs.
  **Scores** shows published best scores from one official source per benchmark (12 of the 24 Start-here so far), each
  with its source link and the date checked, refreshed weekly (`published-scores` loop, or when over a week old); a
  benchmark without a source says "No published score yet". Search, Start here, No Docker needed, every category (More
  topics) and Rescan all stay.
- **Evals › Explore › Questions** (LAB-2064): a benchmark's real questions on this Mac without running it (the dataset
  downloads after a one-line confirm with its size; gated sets show the Hugging Face terms step and `roof eval providers
  set hf --key-file`), one dot per run that saw each, All · Seen in your runs · Any run got wrong · Random 10, and one
  question up close: reference, worked solution, what the model sees, how it's marked, and how each run answered. Run
  just this one opens the run sheet for that question (cost first).
- **Evals › Your evals** (LAB-2065): your eval sets with every case and who solved it (n of m runs on that version),
  hardest first, the floor and the best so far; Build v2 previews the fixes since a version and what was left out, then
  freezes v2 as that version's cases plus the new ones (the old version is never edited); versions with their runs;
  make a set from a repo's fixed bugs in the app. From past sessions (LAB-2079) and From a file of questions (LAB-2078)
  show as coming.
- **Evals › Your evals › Judge** (LAB-2066): label answers with the keyboard (P pass, F fail, S skip, ↑ ↓, Tab to Why,
  Return, ⌘Z undo), likely fails first, each answer with its code check; how far to trust the judge updates after every
  label without a new run (agrees, passes good, fails bad, red under 70 %, too few labels, self-preference); what would
  help; Rubric drafts for the next version; Agreement per source with the judge × label table; Versions; Rebuild judge.
- **Evals › Run** (LAB-2067): one page instead of the run sheet. **What** (your sets, recent benchmarks, + any
  benchmark, a multi-task benchmark's tasks) × **Who**, agents first: Claude Code and Codex **on your subscription
  seats** (C1, CX, with how full each 5-hour window is), OpenCode, Kimi, Gemini CLI and Antigravity shown with why they
  can't run yet; models by key (the rest folded), agents on an API model, models on this Mac and any model id × **How
  much** (questions 5 · All, attempts, temperature, seed, cap per run, where code runs, ••• Advanced task args) and
  **what this run can tell you** (± points, paired). **Cost before you start** per contestant: a share of the seat's
  window for agents, dollars for models (the cap still counts the grader ×1.5); **Start N runs** says why when it can't
  (over the cap, no key, Docker stopped, a seat too full, nothing picked); ↩ starts. The **queue** at the foot: progress,
  the failure reason in the row, waiting for a seat, Cancel, Resume, Results.
- **Agents on your seats** (LAB-2067, HP EV-1): an agent answers each case of your own set headless in a fresh git
  worktree at the commit before the fix, with read-only tools and no API key in its environment; the worktree is removed
  after every case (also on a failure or cancel; leftovers are swept), nothing is committed or pushed. Before Start the
  seat must have room under the router's limit (90 %); mid-run a full seat makes the run wait, never fail. Agents score
  like models and show as Agent everywhere.
- **Evals › Results** (LAB-2068): By eval · All × all · X-ray, your evals and benchmarks with their run counts (failed
  in red) and Export CSV · JSON at the foot. **By eval:** the leaderboard (latest run per contestant, agents first, the
  baseline last and unranked, score, 95 % bar with the floor, cost, $ per right, run date; judged sets show the judge's
  agreement); **Compare** A vs B on the same cases with the verdict in words ("Can't tell them apart yet"), the
  difference with its range and the cases only one solved (See the N cases); **Over time** with possible drops circled
  and what to do (Re-run ×3). Versions are never mixed. **All × all** is the 1.9.37 grid and every run; **X-ray** is a
  read-only table per agent from git (commits, lines added, churn, fixes own work, reverted, followed by a fix).
- **Evals › one run, question by question** (LAB-2069): the facts (answers, tokens, cost, $ per right, time, seed, date),
  Compare with… and Run again; the judged score with its range, the code-checked score and how far to trust the judge;
  All · Wrong · Judge ≠ you (W, ↑ ↓); the transcript (long inputs and tool calls folded, files named highlighted); Code
  check · Judge · You side by side, with P / F to label in place; **Label for the judge** opens the judge with this answer
  first; **Add to a regression set** (and Explore › Questions' **Add to an eval set**) writes the next version of a set,
  never a frozen one. A question's "transcript ›" opens the run at that question.
- **Fixed (stage 1 QA):** Explore › Scores no longer opens a tall gap above the first row (its last column's label had no
  room and wrapped letter by letter); the Evals subtitle and Explore's list footer count benchmarks the same way.
- **Eval engine** (LAB-2061–2069): `run --agent claude_code|codex_cli --seat C1|CX` (agent_runner.py), `estimate --seat`
  (seat share), `power`, `compare`, `leaderboard`, `history`, `evalset add`; `status` carries the contestant, the error's
  last line, what to do and why a run waits; `samples` carries each answer's code check, judge and your label;
  `overview`, `anatomy`, `items`, `item`, `item-results`, `scores`, `run --sample-id`; runs keep the set name and version they ran on and every question's score; contestants (agent,
  model, on this Mac, baseline) on every result; `evalset build --dry-run` and `--extend`, `evalset versions`, solve
  counts in `evalset show`; `judge items`, `queue`, `trust`, `advise`, `rubric`, `versions`, `label --undo`.
- **Retired on purpose:** the Sessions block on a project page and the per-ticket "Open its session (n)" button
  (owner, LAB-2051: "this should just be project"); ▷ Plan a session stays on every open ticket.
- **Resources you can read** (LAB-2052). Same layout, new colours: every number and note at 4.5:1 or more (no more light
  grey on pale green), bars 6 pt on a visible track, charts with a 2 pt line, status pills with an edge, a hover you can
  see, the process panel at full strength, and warning rows (a local model left over, roofd over its line) tinted with an
  amber bar on the left. One Roof itself and the session rows no longer wrap names at 1280 ("One / Roof / app").
  Checked in Daylight, Graphite, Midnight and the pastels by ResourcesContrastTests.
- **A browser shows windows and tabs, and only what is big** (LAB-2053). Opening Chrome shows its windows and tabs, then
  "Using a lot" (helpers or tabs over 250 MB or 10 % CPU, held 30 s so it does not flicker), one line about memory per tab
  (the full Task Manager note is in its ⓘ), and All processes (N) for the full list as before.
- **Close a tab or a window from Resources** (LAB-2054 Chrome, LAB-2060 Safari). ✕ on a tab (on hover; also right-click,
  ⌫ and VoiceOver), Close window per window (asks first with 2 or more tabs), Copy address; the list refreshes after.
  Nothing closes if the tab moved or the window changed since the list was read; the browser is never launched; no new
  permission prompt for Chrome. A browser that does not answer in 10 s offers Force quit. Memory per tab and force-closing
  one tab are not possible (macOS does not map processes to tabs), and the page says so. Brave and Arc stay read-only
  until tested.
- **Loops: the kinds first, details in a card** (LAB-2055). Loops opens on **Kinds**: four cards, Watch · Check ·
  Report · Improve (the ten loop kinds grouped; Other only when a loop has no kind), each with a one-line description,
  its kinds named, a "needs you" or "running" badge, and every loop's name as a chip (filled = yours, outlined =
  built-in), two columns from 960 pt: at 1280 × 800 every loop is visible without scrolling and opens in two clicks.
  A loop's details open in a card over the dimmed page (✕, Esc or a click outside closes it) with everything the full
  page had: facts (now with Output and the kind's family), Run now, Pause / Resume, Stop, Edit, Duplicate as mine,
  Pin, Delete or Reset, fences, outcomes (with the last run) and rounds. A family's page lists its kinds with what they
  produce and one row per loop with its last result ("Never run", "done · Oct 30", "failed ×2") and Start from this.
  **Activity** (beside Kinds, remembered) is the page as it was; its rows, the Outcomes card and the Inbox's Open loop
  open the same card. The Gallery button is replaced by Kinds (in the classic window it stays). Self-test
  `ONEROOF_SELFTEST_LOOPVIEW=kinds|activity|kind:<family>|loop:<id>|empty`.
- **Loops are easier to read** (LAB-2056). A stopped loop shows a plain **Off** chip (was "Not running", struck
  through); no Loops chip is struck through. Field labels, origin, schedule and counts are text2 (4.5:1); the mono "No
  run yet: a sample shows here…" line is gone ("Never run" on a family's page, "Nothing produced yet" in the card);
  cards have strong edges (3:1 against page and card); a disabled Stop, Run now or Pause stays legible (no faded red)
  and says why on hover and to VoiceOver; check bars with no result are a neutral bar, not faded red. Tested per
  token pair in every panel theme (`LoopsContrastTests`).
- **Retired on purpose:** Scroll's Reply, Open ↗ and in-place Allow / Deny (owner, LAB-2044: History is read-only;
  every ask is answered in the Inbox); the Scroll layout key ⌃⌥⌘4 (now free).
- **Retired on purpose:** in the One Roof 1 window, the Needs you list's width drag (LAB-1932): the Inbox has no list
  column. The classic window keeps its Decisions page, list width included.

## 1.9.37 — Your own evals: questions from your repo's real bugs, a model as judge with its agreement measured, a second framework beside Inspect (31 Oct 2026)

- **Your evals** (LAB-1995). `roof eval evalset build --repo <repo>` turns a repo's own fix history into a versioned
  question set: each question is a real bug report (the Linear issue) and the source files as they were before the fix,
  and the model names the files to change, checked by code against the real fix. Listed first in the catalog, priced
  and run at its own size, with a no-model floor beside it (guessing the most-fixed files). From One Roof's own
  history: 20 bugs; Haiku 5.5 finds the right file for 80 % of them, the floor is 40 %.
- **A model as judge, with its agreement measured** (LAB-1996). For answers code can't check, `roof eval judge`
  builds a judge from your rubric and checks it against labels it never saw, from three sources kept apart: yours
  (label in the terminal), code (a fact it can check, e.g. the note points at a file the fix changed) and a stronger
  model applying the rubric (shown as that model's labels, never as yours). Results show the agreement next to every
  judged score: overall, on good answers and on bad ones. Pairwise judging asks both orders; a judge grading its own
  answers, or the model that made the labels, is flagged. First judge, GPT-5 mini on 40 triage notes about One Roof
  bugs: agrees 70 % with Sonnet's labels but fails only half of the bad notes, so it is not trusted yet.
- **Two frameworks, one benchmark** (LAB-1997). `roof eval lmeval` runs EleutherAI's lm-evaluation-harness (MIT) on
  the same local model, recorded as a normal run beside Inspect's. On ARC-Challenge with Qwen3-1.7B on this Mac the
  same 100 questions score 72 % in Inspect and 64 % in lm-eval; Learn › Two frameworks, one benchmark explains why.
- **A run never depends on the folder it was started from** (LAB-1993). A coding-agent run started from a release
  worktree that was removed mid-run finished every question but was marked failed; runs now work in their own folder,
  and a complete, scored log counts as done even if closing fails.

## 1.9.36 — Evals: run any model on any benchmark, read every score with its range; coding agents on SWE-bench; the agent X-ray (31 Oct 2026)

- **Evals place** (⌃⌘8, LAB-EVALS). One Roof installs the eval engine (Inspect AI, MIT) into its own folder with one
  button, then lists every benchmark it knows (129) with a "Start here" shelf of 24 that each teach something: what a
  benchmark measures, its size, what it needs (Docker, internet, a Hugging Face sign-in) and what 50 questions cost on
  a few models.
- **Run sheet with the cost before you start.** Pick tasks and models, questions, attempts and temperature; each run
  shows its estimate (the model, the benchmark's grader model, and cloud sandbox time) and cannot start over its cap.
  Runs queue in the background and keep going when One Roof closes; cancel keeps what finished, resume picks up.
- **Results you can trust.** A model × benchmark grid where every score carries its 95 % range (dashed when there are
  fewer than 30 questions), "Compare two runs" that says when a difference is only noise, every question with the
  answer, the expected answer and the full transcript, cost per correct answer, and CSV/JSON export.
- **Learn evals.** A free guided first run and plain explanations of accuracy, ranges, pass@k, contamination, a model
  as the grader, the harness and chance level, beside the numbers they explain. Help: Evals.
- **Where code runs.** Benchmarks that execute code run on this Mac's Docker, or in a cloud sandbox (Daytona or Modal)
  with nothing installed here.
- **Coding agents as the subject.** Claude Code, Codex, Gemini CLI, Kimi, OpenCode or Antigravity can be the agent
  under test on SWE-bench and other agent benchmarks, so "Claude Code on Haiku" and "Haiku alone" are separate,
  comparable runs. First result: Claude Code on Haiku 5.5 solved a SWE-bench Verified task for $0.024.
- **Agent X-ray** (`roof eval xray`). How much of each agent's code survives (churn, reverts, fix-ups), how often it
  needed you (asks per session, wait for your answer), and what its work would cost on the API. Every agent session
  now carries ONEROOF_AGENT, so a commit hook can sign each agent's commits.
- Keys stay yours: One Roof stores only the path of a key file you chose, never the key, and hides key fragments in
  errors.

## 1.9.35 — Every session knows what the others are doing; Learn grows (new people, deep dives, papers); more accounts per agent (31 Oct 2026)

- **Cross-session memory** (LAB-1971). When you start a session while other work is running, the agent gets a short
  brief before it does anything: the other sessions and what they are on, releases or deploys in progress, today's
  commits and worktrees, the issues in flight and your milestone messages. It works across agents: Claude, Codex,
  Kimi and Antigravity get it from the kit's session-start hook, and OpenCode and Goose now get it in their opening
  message. Facts only, about a second, and silent when nothing else is running.
- **Learn: the shared page does everything the old screens did** (LAB-1893), then the old screens go (LAB-1894). The
  Radio follows One Roof's player, Listen follows the scene that is playing, Transcript has Play from here, posts open
  in an in-app reader with your Learn folders, By folder shows the real folders with previews and Open in Terminal,
  and search uses One Roof's ranking.
- **Learn: new people, deep dives and papers.** Twelve new narrated people in two themes, Pioneers of deep learning
  and The road to the language model (LAB-1966). An optional **Deep dive** on a person's card opens a narrated
  walk-through with worked examples, starting with Jason Liu (LAB-1967). A new **Papers** track, starting with ReAct
  and Lost in the Middle, each traced to the paper's own tables and figures (LAB-1964).
- **Add as many accounts per agent as you need** (LAB-1999). Settings › Seats & accounts: + Add account for Claude,
  Codex, Gemini and Kimi (Codex 2, Gemini 3 …), each with its own folder and a one-time sign-in command; rename or
  remove (the folder is kept). Antigravity, OpenCode and Goose stay on one account: their CLIs cannot keep a second
  sign-in apart.
- **The bottom bar follows what is set up** (LAB-1998). Every agent and account you use shows there (Antigravity,
  OpenCode, Goose and added accounts too), and Settings › Seats & accounts › Bottom bar switches each one off.
- **Clearer icons** (LAB-2002): the rail and the toolbar's place icons are bigger and in the accent colour; labels and
  widths are unchanged.
- **Toolbar on one colour** (LAB-1938), Gallery opens at its top, loop views and Scroll checked in every theme
  (LAB-1939, LAB-1951).
- **Loop notifications only when they matter** (LAB-1940): a loop round notifies you when it needs you or a command
  fails, never for a finished turn.
- **Release tests never touch your loops** (LAB-2001): test copies use a scratch folder, and the release gate fails if
  a run changed your loop definitions.

## 1.9.34 — Loops & all: loops leave the session list and get a home; Full permission mode; verified open-source models; Scroll (31 Oct 2026)

- **Loops get their own home** (LAB-LOOPS). Loop runs no longer show in the session list, its counts, search or Needs
  you: "session" now means one you started (LAB-1933). The Loops page shows runs, every outcome a loop produced, and a
  per-loop drill-down where you approve or reject each one (LAB-1918, LAB-1941). Needs you gains **Loops · Today**:
  what the loops staged overnight, with Approve → open PR, Apply, Open or Dismiss right there (LAB-1919), and a loop
  that stopped shows as a loop item, never a session (LAB-1866). A real **loop editor** with tall, resizable fields
  and help per field (LAB-1920); **describe a loop in plain words** and an agent drafts it, with a preview of the first
  run, examples by kind, and Session › Make This a Loop… (LAB-1921); a **Gallery** of loop kinds with real samples
  (LAB-1922). Your own `*.loop.yaml` loops now show (LAB-1843). New triggers: **when quiet** and **on an event**
  (LAB-1369, LAB-1865). Approving loop work gates it (its check + a judge) before a PR is opened (LAB-1867). Each
  loop's definition and run state are now separate files, so definitions can live in git (LAB-1942). roofd writes
  every run to the outcome ledger and sends one Slack alert when a loop stops (LAB-1848, LAB-1917).
- **Full permission mode** (LAB-1935). Settings › Permissions adds **Full** (never asks) next to Manual, Plan and
  Auto, using each CLI's own no-prompt flag. **Antigravity starts in Full.** Each mode's flags are editable, with
  Reset. Help: what each agent's Auto still asks.
- **Settings fields look editable** (LAB-1934). Model and Extra arguments under Seats & accounts were editable but
  drawn as plain grey text; they are real fields now.
- **Verified open-source coding models for OpenCode and Goose** (LAB-1929, LAB-1930). Fireworks and OpenRouter join
  Together. The New session picker lists 14 open-weight coding models, each checked with both agents (reply, a real
  tool call, memory), with its price.
- **Hosted sessions can start at ~/Projects** (LAB-1931), like every other agent; private folders inside it stay
  protected from reads and edits.
- **The title never sits under the toolbar** (LAB-1932). The window title keeps its own space, shortens or hides
  instead of overlapping, and a check covers every view, rail state and width. The Needs you list column can be
  dragged wider or narrower.
- **Scroll** (LAB-1831). Needs you keeps a Decided history, and a Scroll layout (beside Single · Grid · Wall) shows
  every session's important moments in one feed, where you can answer and reply.
- **Download page counts visits.** The download page sends a cookie-less count of visits and download
  clicks to our own counter. No cookies, nothing personal stored, never slows a download.
- **Faster releases** (LAB-1903): one build, tested and signed as-is, judged against the previous release side by side.

## 1.9.33 — Needs you shows every option; nothing covers the terminal; finished turns wait for you; OpenCode and Goose ready to use (31 Oct 2026)

- **Nothing covers the terminal any more** (LAB-1907). The approval card that sat over an agent's prompt hid the
  agent's own options. Every agent shows its choices on screen and takes a click or a key there, so the card is gone
  from the terminal (hidden, not deleted: it can come back if it is wanted). A quiet "Needs you" line stays in the
  pane's header.
- **Needs you shows every option the prompt shows** (LAB-1839). Not only Allow once / Always allow / Deny: one button
  per option, in the prompt's order and words (Antigravity's four, Kimi's four, Codex's three, Goose's four), each
  pressing that option's own key. An option that takes your words ("No, and tell Claude what to do differently")
  sends what is in the reply box. "Always" options are still remembered as rules.
- **A question offers its own answers** (LAB-1607). Claude's question menus show as the agent drew them, with their
  own choices and "Your own answer", no risk badge and no Allow / Deny. Esc cancels, for every agent.
- **Gemini's sign-in menu, in plain words** (LAB-1825). It is read as a menu (Sign in with Google · Use Gemini API
  Key · Vertex AI), and when the screen says Google no longer supports the sign-in, Needs you says so and points to
  an API key or Antigravity, instead of a High-risk Allow once that brought the same menu back.
- **A finished turn waits in Needs you** (LAB-1827). When an agent finishes and it is your turn, Needs you shows what
  it said last, a box for your next message, **Set aside** (leaves the list, keeps the session) and **Close
  session**. It leaves when you reply here or in the terminal. Works for Goose and OpenCode too, read off their
  screens.
- **OpenCode and Goose, set up and checked end to end** (LAB-1803). Both replied and kept their context on a real
  Together GLM-5.3-Flash session in this release; their prompts show in Needs you with all their options; Goose's
  Deny and OpenCode's Reject work from there. The kit's OpenCode learn and Goose corpus checks pass (LAB-1790,
  LAB-1792).
- The menu bar's Needs you list shows **Allow** only for permission prompts; a finished turn or a menu opens instead.

## 1.9.32 — hosted coding with OpenCode and Goose; the rail stretches (30 Oct 2026)

- **Hosted coding: OpenCode and Goose** (LAB-1799, LAB-1803). Two new agents that run here while the model runs at a
  provider you choose (no local model or GPU). Settings › Hosted coding saves a connection: the exact model ID, a
  credential file (never the key itself), prices and spending ceilings per session and per connection. Their own
  permission prompts stay manual and show in Needs you; scheduled runs stay inside the ceilings.
- **The rail stretches** (LAB-1829). Drag its edge right to make Home · Needs you · Sessions… wider (up to 132 pt,
  room for longer labels), back left to its narrowest, or further to fold it away. Each window keeps its width.
  (1.9.31's rail took a left drag but not a right one.)

## 1.9.31 — Gemini needs an API key; Focus only where it applies; the rail drags; one list of loops; loop checks; shared Learn (30 Oct 2026)

- **Picking Gemini says it needs an API key** (LAB-1826). Google no longer lets Gemini CLI sign in with a personal
  Google account, so "Sign in with Google" fails and asks again. The New session panel now says so when you pick
  Gemini (set GEMINI_API_KEY, or use Antigravity, one click away), and Gemini's card says "API key only".
- **Focus and Single · Grid · Wall show only in Sessions** (LAB-1828). Elsewhere (Learn, Home, Needs you…) they changed
  nothing but the dock, so the toolbar no longer shows them there.
- **The rail drags closed and back open** (LAB-1829). Drag its edge left to fold Home · Needs you · Sessions… away
  (the places then sit in the toolbar), and drag from the window's left edge to bring it back; View › Rail does the
  same. The window remembers it. The Sessions column still drags closed and open on its own.
- **One list of loops: Built-in and Mine** (LAB-1663). The Loops page shows the loops that come with the Agentic
  Engineering kit (labelled Built-in, always off until you switch one on) next to your own (Mine). You can change a
  built-in loop (your copy is kept apart; remove it to go back to the original) or copy one as your own with + New loop.
- **A loop's check copied out of a terminal no longer fails every night** (LAB-1846). A check pasted with the
  terminal's box edge or a sentence after it ("│ bash check.sh. The script passes when …") could not run, so the loop
  failed and stopped. Saving now drops what the copy added, the editor says why a check can't run before you save it,
  and a run with such a check stops at once with that reason.
- **Learn shows the shared Agentic Engineering page** (LAB-1762). The same page every site shows, saved inside the app
  so it works offline and updates with each release. The classic Learn screens are one toggle away.

## 1.9.30 — a question at the end of a turn waits for you in Needs you; the top-left, finished (30 Oct 2026)

- **The top-left, finished** (LAB-1783). No column line sticks up into the toolbar any more: every one ends at the
  toolbar's bottom edge, in every layout. The window's title lines up with the tabs under it, and when nothing is
  left of the centre it starts just after the window's buttons instead of over them.
- **Needs you shows an agent that ended its turn with a question** (LAB-1606). When Claude finishes with a plain
  question ("Should I commit this?"), the session now waits in Needs you, marked **Asked a question**, instead of
  showing as done. The card shows the question and a box for your answer; what you type goes to Claude as its next
  message. Answering in the terminal works too, and either way it leaves Needs you. Sessions started before this
  version pick it up once their agent is started again.

## 1.9.29 — the window keeps its size; the top-left lines up (30 Oct 2026)

- **The window keeps the size you gave it** (LAB-1758). After every install or relaunch, a window you had set to half
  the screen opened as a small box in the screen's top-left corner. The window's saved size was overwritten while
  the window was being built; it is now saved only once it has its real size. A click on a button can no longer
  make the window smaller, and any size change you did not make is written to
  `~/Library/Logs/One Roof/window-frames.log`. A window that is small right now opens small once more: resize it
  one time and it stays.
- **The top-left lines up in every layout** (LAB-1783). The window's close, minimise and zoom buttons sit in the same
  spot at every step and in every place, inside the left strip; the Focus avatar lane is as wide as the rail, so
  the buttons no longer hang over its edge. At Sessions the column is wide enough for the icon row above it. The
  title starts on the same line as the tabs and page headings under it, and the column's divider line shows only
  where there is a column.

## 1.9.28 — switching views is about twice as fast (30 Oct 2026)

- **Full, Wide, Focus and Sessions switch faster** (LAB-1736). Each switch used to hold the window still for 70–120 ms;
  now about half that. Three causes: every switch redrew the whole app (toolbar, rail, tabs, Plan, Learn) instead of
  only what shows the step; the Plan and the session list were rebuilt from scratch on each switch (now they are kept
  and hidden); and the bottom dock's slide laid every panel out again on each frame (it now fades in instead).

## 1.9.27 — Learn: a bigger card, sit-back listening, code that looks like code (29 Oct 2026)

- **Includes 1.9.26** (below), which was not released on its own: the Sessions column drags back open, and the
  window buttons sit inside the rail.
- **The card fills the window** (LAB-1619). Learn › a card's Listen tab no longer sits in a narrow column: the card
  grows with the window, in width and height. The panel on the right (Say it in a session, Pairs with, Read about it,
  Next on the band) is narrower and folds away with Hide side panel; One Roof remembers it.
- **Roll over to the next card** (LAB-1621). When a card finishes, "Next: <title> in 3…" counts down, then the next
  card on the band opens and keeps playing (at the end of a band, the next band's first start-here card). Stay, Esc or
  pressing play cancels it. Speed, voice and captions carry over. Settings › Learn › Auto-advance to the next card
  turns it off.
- **Previous card, next card, back to the band** (LAB-1629). The card's player bar ⏮ ⏭ and Band buttons work in One
  Roof, and One Roof's own player bar has them too.
- **People, in six themes** (LAB-1668). Learn › Context › People worth hearing lists the 41 people by theme (labs,
  coding-agent builders, frameworks, evals, practitioners, strategy), each with a photo or initials and their
  contribution. A person's card shows their profile beside it: role, a short bio, where to start, their main work
  with links, and where they publish. Previous card, next card and the roll-over follow the theme order.
- **Code looks like code** (LAB-1628). Code blocks, a card's Skill file and All cards › By folder previews show code in
  one dark panel, in light and dark mode: monospace, coloured, with Copy, and long lines wrap instead of being cut. A
  SKILL.md shows its front-matter as YAML with the rest rendered below.

## 1.9.26 — the Sessions column drags back open (29 Oct 2026)

- **Drag the Sessions column back open** (LAB-1612). After dragging the column closed, dragging its edge back to the
  right did nothing; only the rail's Sessions button or a step change brought it back. Now the drag reopens it. At
  the Sessions step the rail also stays on screen while the column is closed, so there is always an edge to drag.
- **Window buttons inside the rail** (LAB-1620). The green button no longer sits half across the rail's edge: the three
  buttons move a little to the left, with their usual spacing.

## 1.9.25 — Focus is smooth (29 Oct 2026)

- **Clicking Focus no longer locks the window** (LAB-1601). The click was read as the end of a drag of the Focus
  lane, so the lane and the step fought over its width for about two seconds. Focus now takes a third of a second,
  as smoothly as Full and Wide.
- **Terminals resize once per step.** Switching Full, Wide or Focus no longer re-fits the terminal (and makes the
  agent redraw) on every frame of the switch: the terminal takes its new size when the panels stop.
- **Less work on every width change.** Pages you are not looking at (Files, the catalog, Learn…) no longer take part
  in the window's layout.

## 1.9.24 — permission mode per agent, a steadier session catalog, Needs you fixes, the test harness (29 Oct 2026)

- **Permission mode per agent** (LAB-1600). Settings › Permissions sets how much each agent may do without asking:
  Manual, Plan or Auto (Codex: Manual, Read only, Auto). New sessions start in Auto unless you choose otherwise; the
  New session sheet can change it for one session. Each session shows its mode in its header and in the Plan panel.
- **The session catalog holds still** (LAB-1584). Rows keep their place while the page is open, so a row you act on
  does not jump; a row you resumed stays listed under the filter you found it with. Resume says what it is doing on
  the row itself: Starting…, then its new state, or why it did not work.
- **Resume, stress-tested** (LAB-1583). Every resumable session in a copy of a real profile was resumed one by one
  (35 of 35 came back with their conversation).
- **Search by what a session worked on** (LAB-1585). The catalog's search reads each session's conversation, not just
  its name, and shows the line that matched. Press Return to widen the question with related words from the
  on-device model ("a bug where the screen hangs" also finds stalls and freezes).
- **Needs you** (LAB-1592). A permission you denied, or a question you cancelled, no longer leaves the session stuck in
  Needs you. Claude's newer command prompts show the real command, and prompts with long or wrapped options are
  recognised without hooks.
- **For testing One Roof**: a simulator that runs sessions of every agent over three windows and keeps the
  conversations going, and `app/scripts/oneroof-test`, one command for functional journeys, performance against the
  last release and a side-by-side comparison, with HTML and Markdown reports (LAB-1590–1599).

## 1.9.23 — Claude's last screen stays after it exits (29 Oct 2026)

- **The last screen stays when Claude exits** (LAB-1582). Since 1.9.20 Claude runs in its fullscreen view, which draws
  on a separate screen that the terminal drops on exit, so Ctrl+D twice left an empty terminal. When an agent leaves
  that screen, roofd now copies it into the terminal's history first, so the end of the conversation stays in view.
  Editors and pagers run from a plain shell still clear on exit, as usual. Applies to sessions started after updating.

## 1.9.22 — the Sessions column can be dragged closed again (29 Oct 2026)

- **Drag the Sessions column closed** (LAB-1576). 1.9.21 stopped the column at its narrowest, so it could no longer be
  closed by dragging its edge left. A drag left folds it away again; the old folder panel stays shut. One click on
  Sessions in the rail, or ⌥⌘S, brings the column back.

## 1.9.21 — clicks reach Claude, the Sessions column stays, searchable pickers (29 Oct 2026)

- **Clicks reach Claude's fullscreen view** (LAB-1554). Every plain click in a terminal was turned into a text-selection
  click, so Claude's own buttons ("Jump to bottom") did nothing. When the program in a terminal asks for the mouse,
  clicks now go to it, as in other Mac terminals; hold Option to select text there instead.
- **Dragging the Sessions column can't trap you** (LAB-1556). Dragging its edge far to the left folded the column away
  and opened an old folder panel in its place; closing that left no way back but Home → Sessions. The column now stops
  at its narrowest, and the old panel never opens.
- **Search in New session** (LAB-1559). Team and Project open a list with a search box (type any words, any order;
  ↑ ↓ and Return to pick); the Issue picker's filter is ready to type into as soon as it opens.
- **Active only** (LAB-1571). The Project picker shows In Progress projects only (switch it off to see all); the Issue
  picker has the same switch for In Progress and In Review issues (off by default). Both remember your choice.

## 1.9.20 — terminal text stays whole when a pane changes width (29 Oct 2026)

- **Claude starts in its fullscreen view** (LAB-1550). Claude has two ways of drawing; in the older one it reprinted
  the whole conversation into the terminal's history on every width change (switching Full / Wide, resizing a
  window), so copies piled up at different widths and tables broke. One Roof now starts Claude in the fullscreen view,
  which redraws cleanly at any width. A session already running keeps its old view until restarted
  (`/tui fullscreen` inside it restarts and resumes the same conversation).
- **History reflows after a terminal reconnects** (LAB-1550). When a pane reconnected to its session (switching
  sessions, showing a window again, restarting the app), long wrapped lines came back as fixed line breaks and stayed
  at that width. Wrapped lines now stay wrapped, so older text fills the pane as it widens or narrows. Applies to
  sessions started after the update.

## 1.9.19 — finished sessions really close (29 Oct 2026)

- **Finished sessions close as promised** (LAB-1545). A session whose agent had ended was never actually closed: "Close
  finished" (1.9.16), Close in All sessions and the 10-minute rule (1.9.18) all stopped short because such a session has
  no live agent. They now close the shell the agent left, as described in 1.9.18.

## 1.9.18 — sessions look after themselves (29 Oct 2026)

- **Exiting an agent closes its session after 10 minutes** (LAB-1535). Ctrl+D twice or /exit ends Claude; its terminal
  stays for 10 minutes so you can read the last screen, then the shell and roofd's holder close. The bar says so, and
  says the conversation stays in All sessions (⌃⌘O). Settings › General › When an agent ends: keep, right away,
  10 minutes, 1 hour.
- **Sessions nobody touched for a day close by themselves** (LAB-1535). Never one that is working, waiting for you,
  pinned, a loop, or one that cannot be resumed. Settings › General › Close sessions untouched for. Closing a window
  still only hides it.
- **Remove never deletes** (LAB-1537). A removed session leaves its window's list and stays in All sessions; ⇧⌘T
  brings it back, and resuming it puts it back in its window. Delete forever, in All sessions, asks first.
- **All sessions for maintenance** (LAB-1538). It shows what runs at each level (working, waiting, finished shells);
  Close ends anything that runs, and asks first if an agent is working.
- **Keep agent conversations on this Mac** (LAB-1533). Claude Code deletes its conversations after 30 days unless told
  otherwise, and Resume needs them. One setting for every Claude account: 30 days (Claude's default), 90 days, 1 year
  or Forever. Lowering it asks first. Codex and Kimi keep theirs until you delete them.

## 1.9.17 — the catalog, one click from your sessions (28 Oct 2026)

- **This window · All sessions** (LAB-1530). A switch at the top of the Sessions column: All sessions opens the session
  catalog (every session from every window, by repo, with Resume); This window is today's list. Where older sessions
  left the list, a link says how many and opens them. ⌃⌘O does the same from anywhere.

## 1.9.16 — the session catalog, and no more quit on launch (28 Oct 2026)

- **Session catalog** (View › Session Catalog, LAB-1509). Every session One Roof knows — live and history, every
  window, open or closed — grouped by repo, newest first, with search and Working / Waiting / Finished / History /
  Planned filters. Each row says what it can do: Open (running), Resume (a saved Claude conversation), Launch (planned),
  New terminal here (a shell), or why it cannot be resumed (LAB-1512, LAB-1513).
- **Older Claude sessions found again** (LAB-1511). On first opening the catalog, One Roof matches sessions saved before
  1.9.15 to their conversations on disk — only confident matches (first message within 10 minutes of the launch, and
  the opening message when there was one); the rest say so instead of guessing.
- **Close finished sessions in one step** (LAB-1514). Shells whose agent has ended are closed together; their rows stay.
- **New Session picks its window** (LAB-1514), each window shown with its session count. History older than a day
  leaves the All list (still under Exited and in the catalog; nothing is deleted).
- **Finished sessions tidy themselves** (LAB-1524). When an agent ends, its shell stays so you can read the last
  screen; after an hour untouched One Roof now closes it (Settings › When an agent ends: keep, right away, 15 min,
  1 hour, 4 hours). Never while something runs in it, never a pinned session; the row stays, resumable from the catalog.
- **No more quit on launch** (LAB-1385). A caption claiming a billion-billion steps made the Plan panel try to draw them
  and the app aborted. Step counts are now kept only when they are a real plan (1–50), on load as well.

## 1.9.15 — sessions you can trust: resume, safe saves, honest closing (28 Oct 2026)

- **Every Claude session remembers its conversation** (LAB-1510). One Roof saves the conversation id the first time it
  sees it, so Resume works after the terminal is gone or One Roof restarts. First step of the session catalog (LAB-1509).
- **No more lost updates between roofd and the app** (LAB-1516). When a scheduled run or a loop starts a session, roofd
  writes only the launch fields, and an app save never erases a newer launch.
- **An older One Roof will not open a newer store** (LAB-1517). It says why and writes nothing.
- **roofd tidies its folder** (LAB-1518). Lock and socket files left by sessions that ended without cleaning up are
  removed when roofd starts; live sessions keep theirs.
- **Closing a window says what is in it** (LAB-1485). How many sessions keep running, which agents are working or
  waiting, which are finished shells, and how many are saved rows — no more "keep running in roofd" for an empty window.
- **Repro copies clean up after themselves** (LAB-1486). `app/scripts/test-copy.sh` runs a throwaway copy that always
  stops its roofd and unregisters itself.

## 1.9.14 — All cards › By band shows every card (28 Oct 2026)

- **By band draws the whole deck again** (LAB-1411). Since the deck dropped suits, each band in Learn › All cards ›
  By band showed only its Start here cards (7, 5, 5, 5). Now every band lists all its cards under Start here, track by
  track: Context 35, Loops 62, Evidence 19, Procedure 46. The fix was written for 1.9.9 but missed the release.

## 1.9.13 — the Focus lane, properly (27 Oct 2026)

- **The Focus lane fills in as you drag it** (LAB-1382). Widening the thin avatar lane showed an empty box with one
  avatar until you let go. Now the session list appears as soon as it is wide enough, names cut off at first and more
  of them as it widens, and it stays where you let go. Closing the classic Files panel no longer widens the lane.
- **Focus snaps the lane back** (LAB-1383). With the lane widened, clicking **Focus** (or ⌥⌘F, or 3 · Focus) returns
  to the thin avatar lane; Focus always opens with the thin lane.
- Performance check: two new place-switch scenarios (into/out of Sessions, and between the other places) for
  LAB-1370, the place-switch hitch that is still being worked on.

## 1.9.12 — bug fixes: blank terminals, Current ↓, resume (27 Oct 2026)

- **Terminals no longer come back cut off or blank** (LAB-1365). Since 1.9.10 a terminal you have not shown lately is
  re-attached when you show it again, and roofd redraws its history. A long session's redraw is bigger than roofd's
  4 MB send limit, so roofd dropped the terminal part way: part of the history or nothing when you scrolled back. The
  redraw is now exempt (live output still has the limit). And a terminal resized or re-attached while hidden is
  redrawn in full at its size when it shows, instead of at its old size until the program printed again.
- **Current ↓ and ⌘↓** (LAB-1363). Scrolled up in a terminal, a **Current** button floats at the bottom right; click
  it or press ⌘↓ to jump to the live bottom (⌘↑ to the top).
- **Edge panels wait for you** (LAB-1367, LAB-1368). At Focus the session list (left edge) and the Plan (right edge)
  open after the pointer rests at the edge for a second, not the moment it touches it.
- **The Focus lane widens** (LAB-1366). Drag the thin avatar lane out to see the full session list; drag it back to
  return to avatars. **+N** widens it too.
- **Resume after you quit Claude** (LAB-1362). Quitting Claude (⌃D) keeps the terminal and its text; a strip says the
  session ended, with **Resume** (the same conversation, in the same terminal and folder), **New session** and the
  handoff. "Relaunch", which started a new session, is gone from there.

## 1.9.11 — lighter under heavy output (27 Oct 2026)

- **roofd spends a third less CPU on heavy output** (LAB-1324). A session's process read the terminal a few KB at a
  time, with a wake-up and a hand-off to its parser for each piece; under heavy output those system calls and thread
  wake-ups, not the parsing, were most of its CPU. It now reads everything waiting (up to 64 KB) before forwarding
  and parsing once. Measured with five terminals printing as fast as they can: 1.0 → 0.66 CPU-seconds per MB, total
  CPU about 300–400 % → 200 %. Applies to sessions started after the update (running sessions keep their process).
- Decision record: `docs/decisions/20261027_01_heavy-output-path.md`.

## 1.9.10 — memory, sessions and layout (27 Oct 2026)

- **Terminal memory stays bounded** (LAB-1321). Every terminal you visited stayed alive (about 30 MB each, never
  freed). Now the 8 most recently shown stay live; older ones are freed and attach again when you show them, with
  their text restored by roofd.
- **Quiet session processes** (LAB-1322). Each session's process woke 10 times a second doing nothing; now once a
  second when quiet, four times a second while output flows.
- **Session saves off the main thread** (LAB-1336): written in order on their own queue, and edited-file updates
  from the engines saved together with one rebuild instead of one per session.
- **Smoother resizing and place changes** (LAB-1337): during a live resize only the toolbar band follows each frame
  (the toolbar and Plan fit once at the end); places that share a layout (Learn, Home, Work) no longer re-lay out every
  panel when you move between them.
- **Captions and the feed redraw only what shows them** (LAB-1338): captions, the feed, step chapters and subagents
  live in their own store, so a caption update no longer redraws every view; Home's feed rows redraw only when their
  own entry changes, and their time labels no longer build date formatters on every redraw.
- A terminal re-attached in a test window drew nothing (test windows are off screen and counted as hidden); they now
  count as on screen.

## 1.9.9 — light in the background (27 Oct 2026)

- **Hidden terminals stop drawing** (LAB-1320). The terminal engine was told a terminal was visible once and never
  told otherwise, so terminals behind another pane, in a hidden or minimised window kept rendering. Now each one is
  told when it is hidden and again just before it shows.
- **Learn plays lightly** (LAB-1332). The playback position redrew the whole Learn page twice a second; now only the
  clock and the progress bar redraw. Posts and release notes are parsed once per file change. Learn playing:
  16 % → 4 % CPU, main-thread stalls 54 → 0 a minute.
- **The on-device caption model is asked less, and never blocks** (LAB-1330): at most every 30 s per session, only
  for sessions on screen or when a status changes, off the engines' queue.
- **Transcripts are read incrementally** (LAB-1331, LAB-1335): only what an agent appended since the last read, and
  the Table view reads a terminal's text only when the session wrote something.
- **Less background work** (LAB-1323, LAB-1333, LAB-1334): App Nap is held off only while an agent works or needs
  you (or a schedule is set); the poll slows to every 3 s with no window on screen; timers allow the system to batch
  wake-ups; the resource monitor announces samples only while a view shows them; the "running" marker in a pane is
  looked up when the session writes output, not every 2 s.
- Measured against 1.9.3 with `app/scripts/perf/perf-check.sh`: idle 9.6 % → 0.6 % CPU, six busy terminals 14 % →
  3.8 %, Learn playing 16 % → 4 %.

## 1.9.8 — quiet when idle (26 Oct 2026)

- **One Roof does nothing when nothing changes** (LAB-1314). The app model announced a change twice a second with
  nothing happening (two status values were set again on every poll), so every panel redrew and the main thread
  stalled about once a second. Values are now set only when they change. Measured on the same Mac against 1.9.3:
  idle CPU 9.6 % → 0.6 %, main-thread stalls of 50 ms or more 58 → 0 a minute.
- **No background git storm** (LAB-1319, LAB-1327). Branch and diff counts were read for every session, exited ones
  included, every 10 s (about 240 git processes a minute). Now: every 10 s for a working or visible session, every
  60 s for other live ones, every 5 min for the rest; finding a file's repo no longer starts git at all. Idle: 0
  processes a minute.
- **Lighter redraws** (LAB-1315, LAB-1316, LAB-1317, LAB-1318, LAB-1328). The handoff lookup and the Related in Learn
  ranking are kept instead of being redone in every redraw; the session tab strip has a fixed height instead of being
  measured on every update; the running dot's halo is a Core Animation layer; the poll tick sets the Dock badge only
  when it changes and builds its session table once. Switching places once a second: stall time 251 → 71 ms a
  second; six busy terminals: 14 % → 6 % CPU, stalls 43 → 0 a minute.
- **View timers fire** (LAB-1329). Timers made inside views (the editor's 2 s save flush among them) were made again
  on every redraw and could miss while the app was busy; they are now shared clocks.
- **A performance check in the repo** (LAB-1325): `app/scripts/perf/perf-check.sh` builds a test copy, runs fixed
  scenarios on a copy of a profile, and compares CPU, main-thread stalls, processes started and memory with the 1.9.3
  baseline and each release's targets.

## 1.9.7 — the Files panel closes (26 Oct 2026)

- **The Files panel's × closes it** (LAB-1306). In the new window the file tree lives in the Files tab, but the old
  Files side panel could still come back (from a saved window layout). Its × sent the same action as ⌥⌘B, which in
  the new window opens the Files tab, so clicking × opened a second tree instead of closing the first, and the panel
  could not be closed at all. The × now closes it, and the new window keeps that old panel hidden.

## 1.9.6 — Learn shows the deck's own card pages, a quieter session column (26 Oct 2026)

- **Includes the Table view fix from 1.9.5** (1.9.5 was never published: a test string failed the release check).
- **Learn cards are the deck's own pages** (LAB-1305). A card's Listen tab shows the card's page from the Agentic
  Engineering deck exactly as the repo and GabbleGrid show it (its diagram, steps, sections and its own player)
  instead of One Roof's redrawn scenes. When the page narrates, One Roof's player pauses, and the other way round;
  while One Roof plays the card, the page follows the scene being heard. Transcript, Skill file and the side column
  (say it in a session, pairs, posts, next on the band) stay. One Roof's own scene view remains only for a card
  without a page.
- **The narrow session column shows running sessions only** (LAB-1302). In Focus, exited, parked and not-started
  sessions no longer look like running agents; they are one "+N" button that opens the session list.

## 1.9.5 — Table view on a live terminal (26 Oct 2026)

- **Table view finds tables in a live terminal** (LAB-1299). 1.9.4 was checked with whole lines, but a live
  terminal hands its text over as screen rows: every row wider than the pane is cut at the edge, and after One Roof
  restarts, output that roofd kept is cut again at the width roofd drew it. The Table view showed those pieces
  instead of tables. Cut table rows are now glued back before tables are looked for (a box row is whole once it is
  as wide as its top frame, a Markdown row once it ends with `|`), and text cut at exactly the terminal's width is
  rejoined, so paragraphs wrap at words again. Checked against the owner's own terminal text and the same sample cut
  at 67, 80, 131 and 156 columns.

## 1.9.4 — Table view fixes, one place to type (26 Oct 2026)

- **Table view reads wide tables correctly** (LAB-1299). A box-drawing table printed right before a Markdown table
  swallowed it: the box table's bottom frame didn't end it, so every row ended up merged into one cell and the second
  table became a row. A bottom frame now ends a box table, and the two print as two tables.
- **Table view cells stay on one line** (LAB-1299). Cells are drawn in the terminal's font without wrapping, so the
  columns line up and a wide table scrolls sideways; rows no longer draw over each other, and the row stripes and
  rules run the table's full width. Markdown column alignment (centre, right) is kept.
- **One place to type to an agent** (LAB-1298). You type in the agent's own prompt; One Roof's composer is hidden by
  default and opens with **Compose** in the pane header, shows by itself in the Table view (so you can keep talking
  to the agent there), or stays on with Settings › Always show the composer under agents. Skill and file pickers,
  run as shell and interrupt are all still in it. Its Raw stream chip is gone (Raw is in the session tabs and ⌘R).
- The Focus reminder ("Focus · ⌥⌘F leaves …") shows for a few seconds when Focus starts, then fades.

## 1.9.3 — Table view, remembered windows, fresh Linear projects (26 Oct 2026)

- **Table view replaces Wrap** (LAB-1286, LAB-1271). A pane's **Table** button (also View › Table View) shows the
  session formatted: prose wraps to the pane, and every table is a real table with aligned columns that scrolls
  sideways when it is wider than the pane. Claude sessions read their transcript, so replies appear exactly as
  written, with one short line per tool call; other terminals have their Markdown and box-drawing tables found and
  drawn as tables. Back to live, Table again, or Esc while the view has the keyboard returns to the terminal; Esc in
  the terminal still goes to the agent. The session tabs' "Split ⌘D · Raw ⌘R · Wrap" text is now Split, Raw and
  Table buttons with the keys in their tooltips.
- **One Roof remembers where each window was** (LAB-1281). No main window's position or size was ever saved, so after
  every launch or update windows came back at 1700 × 1000, and a half-screen window could snap back to that shape.
  Opening Learn never changes the window's frame.
- **The project list refreshes from Linear** (LAB-1255): every 30 seconds, when a window comes to the front and when
  you open New session, so renamed and new projects show up. A project's issues are read in full (up to 1,000).
- The seat bars at the foot of the rail are labelled and open Settings › Seats & accounts (LAB-1266).
- Clicking the Focus button at Focus now goes round to Full; ⌥⌘F still leaves Focus.

## 1.9.2 — Learn is three views; clearer Focus button and Plan close (26 Oct 2026)

- **Learn is now three views: Radio, Writing and All cards** (by band, by kind or by folder) (LAB-1274). The Pages
  list and the Course are gone; the deck's skills are all still here. Every link into Learn opens what these views
  show: a skill or Search result opens its card, How Do I…? (⌥⌘/) opens the best-matching card, and One Roof Help opens
  on the Help page.
- Track names under a band's dial no longer print over each other (LAB-1272), and All cards › By folder explains its
  table.
- **The Focus step button explains itself** (LAB-1284): hover it and a hint shows what a click and a hold do and lists
  the four steps, with the current one marked.
- **The Plan panel has a clear close button** (LAB-1285): a round ✕ at the end of its tabs, "Close panel (⌥⌘P)".

## 1.9.1 — A steady terminal: the summary band no longer moves it (26 Oct 2026)

- **The terminal stops jumping** (LAB-1270). The session summary above the terminal grew with every finished step
  (rows under the card, a step list growing to six, "Right now" wrapping between one and two lines), so the terminal
  moved up and down while an agent worked. The summary now starts as its one-line strip in every pane (Summary ▾
  opens it, ▴ closes it), and the open card is one fixed height, about seven rows: the header, then five steps
  beside You asked and Right now; more steps scroll inside the list. The rows of finished steps under the card are
  gone; each step in the list shows its calls and duration instead.
- Releases are notarized with an App Store Connect API key when one is set, so they no longer depend on a keychain
  profile.

## 1.9.0 — One source for agentic engineering; Learn home navigation; All cards by folder (26 Oct 2026)

- **One source for agentic engineering** (LAB-1257). One Roof no longer writes any agentic-engineering content of its
  own. Every build packages the Agentic Engineering deck from its repository's main branch: every skill and card, the
  12-lesson course and the two hooks. Learn's bands (Context · Loops · Evidence · Procedure), plain track names and By
  kind groups now come from the deck's catalog; Learn looks and works exactly as before. The 17 older starter skills
  are gone (six were stale copies that could override the deck's newer versions), and skill linking only ever links
  the deck's skills. The routing rules are One Roof's own settings; your copies in `~/.config/oneroof/agent-routing/`
  still win.
- **Learn's Radio home is the way in** (LAB-1247). Clicking a band key opens that band's page, so you choose what to
  hear before anything plays, and each "On this band" chip opens the band at that track. Playback starts only from
  the play controls; the band page has a breadcrumb back to Radio.
- **All cards › By folder** (LAB-1253): the skills folder exactly as this build packages it, with each folder's band
  and size. Select a folder to play it or list its cards, a skill to see its files and send it to a session, or a
  file to read SKILL.md, spec.json or video.yaml right there.

## 1.8.2 — Backlog fixes: subagents, toolbar, Grid, Writing, busy terminals (26 Oct 2026)

- **The Subagents column is gone** (LAB-1240). It opened on its own beside the terminal with no way to close it; open a
  session's Subagents tab instead. The classic window keeps its column.
- **The toolbar no longer clips Focus or + New** (LAB-1237). The title truncates first, then the shortcut labels and
  Single · Grid · Wall step aside (still in the View menu).
- **The window goes down to 600 pt**, about a third of the screen (LAB-831). The Plan folds to its edge tab when it no
  longer fits; the session tabs and the status dock shorten instead of spilling over. Switching places never resizes
  the window (LAB-874), and a dragged session-column or Plan width is kept reliably (LAB-829).
- **Tooltips on every toolbar icon** (LAB-1236), including the place icons, which had none in the title bar.
- **Grid shows every live session, two across** (LAB-1239), as many rows as needed, and scrolls; ⌥⌘arrows scroll the
  focused tile into view. Back on Single, a session picked in the Grid now shows its own pane.
- The terminal pane header no longer shows loose shortcut text (LAB-826); the shortcuts are in tooltips and menus.
- While you read an earlier step, a second **Back to current** floats at the bottom of the terminal (LAB-825).
- **A busy terminal says so** (LAB-861): when a program other than the shell is in front (a local web server, say), the
  pane header shows "running: <command>" with a Stop button that sends Ctrl-C.
- **Learn › Writing fills in from the Zibajoon blog** (LAB-1251): the same hub the sites read, saved on this Mac so posts,
  the broadcast schedule and each band's posts show at once and offline. Posts in your Learn folders still appear and
  win on the same name. Diagrams and charts are drawn only on the web version, linked from each post.
- **Machine lists Chrome's open tabs by window** (LAB-853), with title and site, and folds the anonymous "Tab or site"
  processes into one row with their total memory. If One Roof isn't allowed to read the browser yet, one line says why.

## 1.8.1 — Learn as designed, and fixes from a real profile (26 Oct 2026)

- ⌥⌘F leaves Focus again at step 3, so a window can no longer stay stuck in Focus with no dock or session list.
- A window you had in 0.5.2.9 opens once at Full, with the Plan and the full dock showing, instead of folding them away.
- Sessions comes back at the step you left it at after you visit Home, Work or another place (it reset to step 1).
- The selected session always shows in the list, even when it is past the first four exited ones.
- The Files and Changes tabs, ⌥⌘R and Review Changes open the repo the session works in, not the workspace root it
  started in ("not in a git repo").
- A coloured window shows its colour again: a stripe under the toolbar.
- The session column and Plan keep the width you drag them to.
- **Learn redrawn to the design** (LAB-1233): one header across the top of Learn (where you are on the left; the card's
  actions, Radio · Writing · All cards · Pages and "How do I…? or search" on the right), with no separate band above it.
  Radio is now the dial: the dot-grid speaker with play, speed and next keys, a dark now-playing display with the whole
  deck drawn as a dial you can click to tune in, the four bands (Context, Loops, Evidence, Procedure) as keys, the knob,
  and the programmes. New: each band's own page, a card station with Listen (scene by scene, following the narration),
  Transcript and Skill file tabs, programmes that play in order, All cards as a map (by band or by kind) with search,
  and Writing with a post reader for posts found in your Learn folders. Pages (today's Learn) keeps every feature and
  now sits in the panel theme with Play page, Use in a session ▾ and Open in browser in the header.
- **Tests no longer touch your running roofd.** A self-test or fresh-profile run gets its own roofd folder and never
  registers the background item, and the capture script unregisters its test bundle afterwards. Before, a test build
  could take over the installed app's daemon (your sessions kept running, but were served by the test build).
- **Deck cards play again.** The bundled 0.2.0 deck wrote its narration list in a form Learn did not recognise, so a
  card's Play did nothing; it plays now. Playing a band or a programme queues the cards that follow (shown under Up
  next in the player's queue).

## 1.8.0 — Wall, seat routing rules and Learn Radio (26 Oct 2026)

- **Wall** (⌃⌥⌘3 or the layout control, LAB-1127): every window's live sessions on one page — ten tiles, fifteen on
  a very wide screen — each with its window, state, Right now line and last terminal lines. Click a tile to open that
  window on that session; Esc or ‹ Single goes back.
- **Seat routing rules** in Settings › Seats & accounts: the point at which a running objective step hands off to
  another agent (and new work skips a seat), and whether reviews go to a different model family. The router already
  followed these rules; now you can see and change them.
- **Learn Radio and All cards** (Learn › Radio, All cards): the Agentic Engineering deck as bands you tune into, with a
  now-playing panel that drives the player (it keeps playing while you work) and each band's narrated cards; All cards
  is the whole deck by suit and band. Learn's pages stay the first view.

## 1.7.0 — the composer and Grid (26 Oct 2026)

- **A real composer under every agent's terminal** (LAB-1125, NEW-1): type your message in the box and press ↩; it
  goes to the agent as if typed in the terminal. ⇧↩ adds a line, ↑ brings back what you sent, ⌃↩ runs it as a shell
  command (Claude's ! mode), ⌘. interrupts, and each session keeps its draft. While an agent waits on a decision the
  composer holds your text instead of sending it (Enter would answer the prompt): answer the card first.
- **Grid** (NEW-2, ⌃⌥⌘2 or the layout control): up to four live sessions of the window side by side, six on a wide
  window, each with its own terminal, composer and focus ring; ⌥⌘arrows move between tiles; Single puts your own panes
  back. Wall arrives in 1.8.0.
- The classic window stays available (Settings › General › Classic layout); its removal waits for your call (LAB-1225).

## 1.6.0 — the new window is the One Roof window (26 Oct 2026)

- **One Roof opens in the new window** (LAB-1091, milestone 6). If you never picked a window, you move to it now;
  Settings › General › Classic layout brings the 0.5.2.9 window back (and stays chosen), and Use the new window…
  there switches again.
- **Menus with the new names:** View has Home, Needs You, Sessions ⌘L, Work, Machine, Loops, Learn, Subagents; Single ·
  Grid · Wall (Grid and Wall arrive in 1.7.0 and 1.8.0); Focus: Step On ⌥⌘F and Step Back ⇧⌥⌘F; Sessions Column,
  Plan, Files Tab (⌥⌘B opens the Files tab), Changes, Dock ⌃⌘J and Look…. Shortcuts you set under the old names keep
  working. Edit gains **Copy Session Output** (the shown terminal's screen).
- **Fixes:** the app no longer crashes on a menu when only a pop-out or Roof window is left open (since 1.2.0, both
  windows); the editor in the Files tab no longer hides the start of every line; the Learn player and Run · Debug no
  longer cover Single · Grid · Wall; ⌥⌘C no longer resizes the new window (it brings the terminal forward); the hidden
  ⌃⌘1–7 place keys no longer clash with Learn's and Loops' shortcuts; a page (Settings, Help) closes when you pick a
  session from a notification, link or the menu bar; ⇧⌘A opens every session's subagents.

## 1.5.0 — Settings, Help and Setup in the new window (26 Oct 2026)

- **Settings, Help and Release notes open as pages** over the place you are in (LAB-997, milestone 5 of the new
  window; still off by default). The rail stays; Esc, ⌘[ or ‹ Back returns.
- **Settings has nine panes:** General, Appearance, Seats & accounts, Notifications, On-device model, Foundations,
  Learn, Shortcuts and **Updates** (this version, roofd, release notes, and Check now, which opens the download page).
  Every setting from before is in one of them.
- **Classic layout** (Settings › General) switches back to the 0.5.2.9 window after a restart, and **Use the new
  window…** in the classic window's Settings switches again.
- **Done when required** (off by default): New session waits for a Done when.
- **Foundations › Fix all** runs every failing check's fix in one terminal, one after another.
- **Setup** comes in three steps (agents; folders and tools; kit, look and Linear) and ends with Open One Roof.
## 1.4.1 — the places, part 2, in the new window (26 Oct 2026)

- **Needs you** (still behind the new-window setting): the card's button says **Always allow this** (the tooltip says
  what it allows and where), the count sits by the title, and a line under the buttons lists the keys.
- **Objectives:** **Send all to** puts every step of a plan on one seat this Mac has (each step's pickers still change
  it; the router's Route all steps stays).
- **Board** groups by Status, Agent or Project; **Loops** rows show each loop's trigger, limits and repo, where it
  stands, its last checks and its state.
- With the setting off, nothing changes.

## 1.4.0 — the places, part 1, in the new window (26 Oct 2026)

- **Places redrawn** (LAB-973, milestone 4 of the new window; still off by default): Home, Needs you, Work, Machine
  and Loops sit flat on the window's colour with white cards, as in the design.
- **Machine:** four meters (One Roof memory, CPU, this Mac, roofd), then this Mac by app beside One Roof itself and the
  sessions (this window's first). Sort, Quit, End and leftovers are all still there.
- **Loops:** the loops beside a **Tonight** panel (scheduled sessions and nightly loops, + Schedule a session, what
  ran last night); a loop opens as its own page (‹ Loops or ⌘[ back) with its **fences**: what is enforced and what the
  loop is only told.
- **Needs you › Rules:** click "Earlier today · n decided · m rules learned" to see your always-allow rules (Remove)
  and what you decided today.
- **Home:** + New objective beside + New work item; active projects show their done percentage.
- With the setting off, nothing changes. Next: 1.4.1 finishes the places (Work, the planner, plan approval, rows).

## 1.3.0 — Looks, Search and the row menu in the new window (26 Oct 2026)

- **Looks** (LAB-962, milestone 3 of the new window; still off by default): Settings › Appearance opens on six looks —
  Sky Studio, Mint Garden, Lavender Dusk, Peach Paper, Daylight, Midnight — each setting every panel at once.
  Customize each panel… keeps today's per-panel grid; text size, Follow macOS, row colours, sticker style and the
  window's colour sit below.
- **Search ⌘K** groups what it finds by source (views, actions, windows, decisions, Roof windows, looks, sessions,
  objectives, projects, the selected repo's files, skills, Learn) with Learn's best answer first and "Show all n" under a
  long group. **⌘↩ sends what you typed to the selected session.**
- **Right-click a session** for Rename…, Schedule, Interrupt, Send Handoff and a Copy menu too; the menu ends Close
  Agent… · Delete · Remove Exited Sessions….
- **Find in Workspace ⇧⌘S** fills the centre on its own, and Markdown, HTML, folder and search pages follow the window's
  look instead of the terminal's colours.
- With the setting off, nothing changes.

## 1.2.0 — session tabs and the Plan inspector in the new window (26 Oct 2026)

- **Session tabs** (LAB-929, milestone 2 of the new window; still off by default): Terminal · Files · Changes · Subagents
  · + Terminal above the terminal card, with Split ⌘D · Raw ⌘R · Wrap on the right.
- **Files** is the session's file tree beside the editor, with the open files as tabs (unsaved files keep their dot).
  Every editor feature stays: Outline · Problems · Git, Ask ⌘I, the claim banner, the Run dock, Markdown and HTML preview.
  **Split editor ⌘\** now shows a second open file beside the one you edit (for reading; open its tab to edit it).
- **Changes** is Review changes for the session's repo, plus **Ask the agent to commit** (it never pushes) and
  **Discard…**, which asks first and only restores files the last commit has; new, renamed and binary files are kept.
- **Subagents** shows a card per subagent (asked, doing or done, model, tokens, age) and the files they touched;
  Trace ▸ and Whole trace ▸ open today's trace, ‹ Subagents goes back.
- **The Plan inspector** has one row of text tabs: Plan · Ticket · Notes · Files · Usage.
- **Always allow** on a terminal's approval card shows Undo for 5 seconds, as in Needs you.
- With the setting off, nothing changes.

## 1.1.0 — the new window's shell, behind a setting (26 Oct 2026)

- **The One Roof 1 window, part 1** (LAB-929, milestone 1 of the new window; still off by default). With the new-window
  setting on, a window has places down a rail or as a row of icons (Home, Needs you, Sessions, Work, Machine, Loops,
  Learn), a session column with a window switcher, search and filter chips, the terminal as a rounded card, the Plan as
  an inspector or a slim edge tab, and a dock with seats, roofd, the startup check, Mac load, Needs you and Tonight.
- **The Focus ladder:** ⌥⌘F steps from everything (Full) to Sessions, Wide and Focus (just the terminal), ⇧⌥⌘F steps
  back, and each window remembers its step. At Focus, hover the left edge for the session list; the Plan slides over the
  terminal from its edge tab without moving it. ⌃⌘J folds or opens the dock; ⌃⌘1–⌃⌘7 open the places.
- Every place still opens the view you know until it gets its own new page in 1.4.0; with the setting off, nothing
  changes.

## 1.0.0 — One Roof 1: groundwork for the new window (26 Oct 2026)

- **Version numbers are now 1.x.y** (LAB-1209): 1 is the major release, x the milestone, y a fix or a smaller step
  inside it. This build is milestone 0 of the new window; 1.1.0 to 1.6.0 follow, and 1.6.0 turns the new window on.
- **Nothing changes on screen yet.** This release adds the groundwork for the new One Roof window behind a setting
  that is off: looks (six presets that set every panel at once), the Focus ladder, places, and per-window memory of
  each (LAB-921).
- Everything One Roof 0.5.2.9 does is written down as a checklist the new window must keep, line by line.

## 0.5.2.9 — Agentic Engineering cards play as animated explainers (25 Oct 2026)

- **Every card in Learn is new** (LAB-918, from Agentic Engineering 0.2.0). Each of the 156 cards now plays as a short
  animated explainer: one diagram per section, the step being narrated lights up, dots run along its arrows, and the
  panel beside it shows the same words the voice says. Plain-language narration, a warmer voice, all offline.

## 0.5.2.8 — every Agentic Engineering card opens as a card (25 Oct 2026)

- **No more raw text in Learn** (LAB-858). Four new cards (context-as-structure, handoff-read, weekly-review, cost-check)
  opened their skill file as plain text from the track pages, and two older cards (slack-dm-bot, plan-objective) had no
  narrated page at all. All 156 cards now open as narrated cards with audio.

## 0.5.2.7 — Agentic Engineering, bundled (25 Oct 2026)

- **The whole Agentic Engineering deck ships inside One Roof** (LAB-768). Learn (⇧⌘E) now has every narrated card, the
  deck's home and track pages, and all their audio, offline. The skills come too: One Roof links them into each agent's
  skills folder alongside its own, and never replaces a link that already points at your own copy of a skill.
- **No folder to choose.** Settings and first-run Setup no longer ask for an agentic-engineering folder; they show what is
  bundled. (Developers can still point One Roof elsewhere with `ONEROOF_AE_PATH`.)

## 0.5.2.6 — files open as tabs (24 Oct 2026)

- **Files open as tabs beside the terminals** (LAB-799). Opening a Markdown file, image, page, folder or code file used
  to replace the terminals in the centre. Now a strip at the top of the centre shows **Terminals** and one tab per open
  file: click Terminals to get them back as you left them, click a file's tab to see it again, and × closes it. Closing
  the last file brings the terminals back.

## 0.5.2.5 — the bug backlog (24 Oct 2026)

Fixes for the 23 One Roof bugs in the LAB-ONEROOF-BUGS backlog. Each one stays open until it is checked in this build.

**Windows**
- **A session stays in the window it was made in** (LAB-705). A new session used to join whichever window was in front
  when its launch finished, and a closed window's sessions showed up in the first window. Now a window lists only its
  own sessions; a closed window's sessions wait for it (Window › Workspaces reopens it).
- **Every window comes back after a quit or an install** (LAB-706). Quitting no longer counts as closing each window.
- **Move to Window › New Workspace Window… moves the session** (LAB-707), and **Open in New Window opens it** (LAB-708).

**Layout**
- **The window keeps its size** (LAB-596, LAB-653). The panels' minimum widths now fit the window, so opening Files or
  leaving the editor never grows it, a title-bar double-click never shrinks it, and quick clicks on toolbar tabs no
  longer count as a double-click.
- **The Sessions panel is a badge rail only while it is narrow** (LAB-651, LAB-714). Opening a file no longer leaves it
  stuck as icons; drag it wider or click the chevron at the top of the rail.
- **Sessions · Files · Terminal · Plan stay visible in the toolbar** (LAB-715); a long window name truncates instead,
  and anything that does overflow works from ».

**Terminal**
- **No blank block in terminal output after a reattach** (LAB-606). Terminals start at their real size, and roofd waits
  for that size before it redraws the session.
- **Wrap** (LAB-657): a toggle at the top right of each pane shows the terminal's text re-wrapped at word boundaries
  for reading; click it again to type in the live terminal.
- **The permission card shows the whole question** (LAB-716), and its buttons say what they do: Allow once, Always
  allow, Deny, Reply…. Always allow is hidden for prompts One Roof cannot read.
- **New Terminal from the centre panel** (LAB-745): New Terminal Here and Split Right with New Terminal in the
  terminal's right-click menu, a + Terminal button in the pane header, and New terminal in an empty pane.
- **Exited terminals move to Exited** (LAB-726) instead of staying in Active under their parent.

**Overview, Subagents, Learn**
- **Feed: newest on top** (LAB-591), resizable (drag the gap beside it), and each row says what happened, which agent,
  and whether it needs you; the session name shows once, on one line, and repeated events fold into one (LAB-659).
- **Overview drops its Board and Decisions sub-tabs** (LAB-593); they repeated the toolbar tabs.
- **Agents lists each live session with the subagents (lanes) it is running** (LAB-635).
- **Subagents timeline labels no longer overlap** (LAB-694), and the detail card explains itself: the task, who gave
  it, its status, its own final report, and the files it changed (LAB-695).
- **Career Agent is no longer in Learn** (LAB-713).

**New session**
- **The opening message is built from what you pick** (LAB-638): Where Are We, then the team, project and issues by key
  and title, then your own words. It follows your picks until you edit it.
- **Done when is explained** (LAB-639): it is told to the agent ("when that is true, tell me and stop there"); it never
  ends the session or runs last call.

## 0.5.2.4 — Back to agent, for real (23 Oct 2026)

- **Back to agent puts the run window away** (LAB-598). The floating run window stayed on top of the agent's terminal,
  so in 0.5.2.2 and 0.5.2.3 Back to agent seemed to do nothing. It now steps the run window out of the way and gives
  the agent's terminal the keyboard. The run terminal keeps running; the next Run in Terminal, or **Show window** on its
  ↳ row in Sessions, brings it back.

## 0.5.2.3 — Back to agent (23 Oct 2026)

- **Back to agent works** (LAB-598). In a run terminal's floating window, **Back to agent** now brings the agent's
  window forward on its terminal and gives it the keyboard. In 0.5.2.2 it only selected the agent, and the floating run
  window kept the keyboard, so nothing seemed to happen.

## 0.5.2.2 — no repeated notification prompt (23 Oct 2026)

- **"Allow notifications" no longer comes back again and again** (LAB-718). One Roof now reads macOS's own answer
  every time instead of remembering the first one, so it only asks when macOS has never been asked, and at most once
  per launch. Allowing One Roof in System Settings › Notifications takes effect straight away, without a restart.
  Settings › General shows no button once notifications are allowed, and **Open Notification Settings…** when they
  are turned off (macOS will not ask a second time).

## 0.5.2.1 — round 2 fixes (23 Oct 2026)

Two things in 0.5.2 did not work on a real Mac. This fix build makes them work.

- **Loops work in their own worktree from the first check** (LAB-677). In 0.5.2 roofd read every command's result as
  "success", so the loop's worktree was never made, its first check failed with "Folder not found", round 1 started in
  a folder that did not exist, and a failing check could have counted as a pass. roofd now reads real exit codes, makes
  and checks the worktree before the first check, and never starts a round outside it. A loop whose id starts with
  `loop-` no longer gets a doubled `loop-loop-` folder.
- **Get the model is in Settings › Foundations too** (LAB-675). In 0.5.2 the button showed only on the Foundations
  check; the Settings model row now has it, and the folder rows no longer do.

## 0.5.2 — loops, notifications, a model you may use for anything (23 Oct 2026)

Round 2 of One Roof 0.5.

- **Loops** (LAB-86). A new Loops screen (View › Loops, or "Loops" in the command palette) for work that repeats
  until a check passes, or runs every night. Give a loop a goal, a check command (exit 0 = done), an agent and limits
  (default 8 rounds, 3 hours, stop when the same failure repeats twice). One Roof runs the check and decides whether
  another round starts; the agent works in the loop's own worktree (`<repo>/.worktrees/loop-<id>`), never in your
  checkout, and nothing is pushed or merged. Loops run with One Roof open or closed. A round that asks permission shows
  in Decisions. **Test the check** before you save; start from **Fix until green** or **Nightly tidy**. Help › Loops.
- **Desktop notifications** (LAB-197). One Roof tells you when an agent needs you, when one finishes its turn, and
  when a command that ran longer than 30 s finishes in a terminal you are not looking at; programs' own notifications
  (OSC 9 and 777) come through too. Click one to jump to the session. Turn each kind on or off in Settings › General.
- **Run in Terminal** (LAB-598). Select a command in a terminal, right-click › Run in Terminal: One Roof types it into
  the agent's own run terminal (a shell in the same repo, in a small floating window) and you press Return to run it.
  One run terminal per agent, listed under it; **Back to agent** returns you.
- **Issue quality bar** (LAB-533). Pick issues marks issues that are missing what their type needs (for a bug: steps
  to reproduce, expected vs actual, where seen) as **not ready**, with a filter chip; the Ticket tab shows what is
  missing. Help › Issue quality bar.
- **The on-device model is now Qwen3 1.7B (Apache-2.0)** (LAB-673, LAB-674), replacing Arch-Router 1.5B, whose licence
  did not allow commercial use. On 38 test sentences it picks the right task kind 37 times (Arch-Router: 32), in about
  0.15 s. If Settings still points at Arch-Router it keeps working, with a note about its licence.
- **Get the model** (LAB-675). One click in Settings › Foundations, or on the Foundations check, downloads the model
  (1.1 GB), checks its size and SHA-256, and installs it with its licence. Stop and continue later; a file that does
  not match is thrown away.
- Captions ask the model for a fixed reply shape, so fewer are rejected. Resources names the model a leftover
  llama-server is running. Third-party notices now ship in the app.

## 0.5.1.1 — round 1 fixes (23 Oct 2026)

Two things in 0.5.1 did not work on a real Mac. This fix build makes them work.

- **The window name really is big and bold now** (LAB-590). In 0.5.1 the name at the top showed in plain, regular
  text with no colour. It is now large and bold, drawn in the window's colour with a small swatch when it has one;
  click it for Rename, Colour and the other windows.
- **Subagents show up in Overview and Subagents** (LAB-652, LAB-595). One Roof now finds each Claude session's exact
  conversation from its running claude process, instead of matching titles that rarely agree, and reads every
  subagent's own file, so subagents from early in a long session are found too. A subagent started in the background
  no longer shows as finished the moment it starts.

## 0.5.1 — window names, formatted files (23 Oct 2026)

The first release of One Roof 0.5 (round 1 of 5). It also carries the two fixes that were waiting for 0.4.11.

- **Each window has a big, bold name and its own colour** (LAB-509, LAB-590). Click the window's name at the top (or
  use Window › Rename Window… and Window › Window Colour). A coloured window gets a tinted title bar with the name and
  a stripe in that colour, so several windows are easy to tell apart. Mission Control and the Window menu show the
  name. A window with no colour looks as before.
- **Every window shows which One Roof is running** (LAB-526): "One Roof 0.5.1 (15)" next to "window N of M"; click it
  for these release notes. The sidebar footer shows roofd's real version instead of a stale "roofd 0.4.0", and
  quietly notes "older than app" while a roofd from an older One Roof is still running.
- **Four pastel themes** (LAB-601): Mint, Sky, Lavender and Peach, for any panel and the terminal, beside Daylight,
  Graphite and Midnight (Settings › Appearance or View › Theme). They turn Midnight in Dark Mode when following macOS.
- **Markdown opens formatted** (LAB-479). A `.md` file shows as a proper page in the centre panel: headings, nested
  and task lists, tables, coloured code blocks with Copy, quotes and images next to the file. Links to other files
  open in the viewer, `#links` jump to the heading, web links open in your browser. **Preview | Source** at the top
  switches to the editor and back; the preview shows unsaved edits.
- **HTML opens like a browser page** (LAB-480). `.html` files render in the centre panel with their CSS, scripts and
  images (relative paths across the repo work). Clicked web links open in your browser. **Preview | Source** edits
  the page, and ↻ reloads it from disk.
- **Subagents hang under their agent in Overview** (LAB-595). Each session in a window card shows the subagents it
  started, joined to it by tree lines, with a status dot, what each is doing and how long it has run. Click one to
  open its trace.
- **Settings › Allow scheduled runs says what it does** (LAB-285): roofd starts Tonight, Nightly and repeating
  sessions with One Roof open or closed. Leftover code for an old launchd scheduler that was never used is gone.
- **Browser tabs by name** (LAB-554). In Resources › This Mac, open Chrome (or Brave, Edge, Arc, Vivaldi, Opera,
  Safari) and press **Show tab names**: its open tabs are listed by site with their titles, and clicking one brings it
  forward. macOS asks once whether One Roof may control the browser. Memory per tab stays in the browser's Task
  Manager (⇧Esc), because macOS does not say which process is which tab.
- **A force-quit no longer leaves the local model running** (LAB-549). The on-device model (llama-server) now runs
  under a small watchdog that stops it within about 2 seconds of One Roof ending, however it ended: Quit, Force Quit,
  a crash. One that an older version left behind counts in One Roof's figures at the top of Resources, and the model
  is restarted if it ever grows past 3 GB (one grew to 8.4 GB over a day on 22 Oct).

## 0.4.10 — the whole Mac in Resources (22 Oct 2026)

- **Resources covers the whole Mac** (LAB-544). A new **This Mac, by app** card lists every app with its memory and
  CPU; open one to see its processes, with Chrome's (and other Chromium apps') helpers named: tab or site, extension,
  GPU, network … **Quit** an app or **End** a process from there, after a confirmation. One Roof's leftovers (a local
  model a force-quit left running, roofd from older builds) show at the top with **Stop**, and One Roof stops a
  left-over local model by itself when it starts.
- **Pick issues refreshes from Linear** (LAB-546): on opening, on every chip click, every minute, and with a ↻ button,
  so new issues show up without restarting. **Columns sort** (LAB-547): Key (by number), Title, State, and the new
  Created and Updated columns.
- **Narrow plan panel fits** (LAB-548): the tab bar tightens, then shows icons, instead of pushing the panel off both
  edges. The Ticket tab's state buttons no longer wrap letter by letter; when they don't fit they become one
  **Move to** menu (LAB-530).

## 0.4.9 — no more freeze (22 Oct 2026)

- **0.4.8 froze the window** (LAB-540). The Artifacts tab's label worked out its count by rereading the handoff folder
  on every redraw, several times per redraw, so the window never caught up. The list is now kept and refreshed in the
  background (when the session changes, and every 10 s for new handoffs), and the folder is matched with one pattern.

## 0.4.8 — the backlog batch (22 Oct 2026)

- **Sessions list stays put** (LAB-515, LAB-490). Working, Ready and Idle are one **Active** group and chip (the row's
  dot and caption still say which). Rows keep their place while agents work and rest, and a status moves a row to
  another group only once it has held (2 s for Needs you, 6 s otherwise). Chips: All · Needs you · Active · Exited.
- **Rename persists** (LAB-487). The plan panel wrote its own stale copy of every field back when you left a session,
  undoing a rename made from the menu or popover. It now saves only the fields you edited there. **Notes › Save** says
  Saved (with the time) or Unsaved changes (LAB-512).
- **Ticket tab lists the issues a session works on** (LAB-511): keys in its name, opening message, notes and terminal
  ("LAB-474", "bugs 298 and 460"), with their Linear title and state and one-click Attach.
- **Artifacts tab is the session's own** (LAB-513): files its agent wrote or edited (kept after each turn), its plan,
  handoffs it wrote, and screenshots it was given. The exited pane offers only a handoff written during the session
  (LAB-510).
- **Opening messages start with Where Are We** (LAB-491), anchored in the session's project and team.
- **Toolbar toggles in panel order: Sessions · Files · Terminal · Plan** (LAB-522); Terminal is new. A toolbar
  double-click no longer shrinks a window that fills the screen (LAB-520). The pane header is never cut off (LAB-521).
- **Finder icons in the Files panel** (LAB-478).
- **Dotted project codes** like LAB-ONEROOF-v0.50 are read whole; their commit tag drops the dot (LAB-519).
- **Ask to fix** won't type into a working or waiting agent (LAB-284).
- **roofd repairs its background item** when launchd's job is stuck after a dev → release switch (LAB-516). CI runs
  roofd's tests again (LAB-283).

## 0.4.7 — pick issues in a panel (21 Oct 2026)

- **Pick issues in a panel you can resize and read** (LAB-523). Issue ▾ in New session opens a **Pick issues** panel
  beside the sheet instead of a fixed popover: a table with resizable columns (tick · order · key · title · state), the
  rows in one order (In Progress, To do, Backlog, In Review last), state filters with counts, a filter that also
  searches the description, and a pane under the table that shows the selected issue in full before you add it. The
  panel remembers its size.
- **Ticking an issue no longer moves it** (LAB-527). Picked issues used to jump to the top, so the list scrolled under
  the pointer. Rows stay put; a **Picked** chip shows just the ones you ticked, in the order you ticked them.
- **The opening message names every picked issue** (LAB-528). Once you had typed into the opening message it stopped
  following your picks, so a session started on 20 issues told its agent about the first 3. Your words now stay and
  only the list of issues in the message changes as you tick.
- **Agents in a session reach the right roofd** (LAB-529). One Roof opened from a terminal inside one of its own
  sessions passed that session's roofd path on to every new session, so agents could call an older roofd (their issue
  updates failed). Each session now gets its own.
- **Small fixes.** A finished turn's caption says **Ready**, the same word as its status (it said Done) (LAB-241). The
  exited pane's **Open … handoff** also finds a handoff named after any of the session's issues and says which one, and
  no longer matches a longer id that merely contains the key (LAB-250).

## 0.4.6 — one session on several issues (21 Oct 2026)

- **Start one session on several issues** (LAB-518). In New session, **Issue ▾** is now a checklist: tick several of the
  project's open issues (active, to do or backlog) and One Roof makes one session for all of them, named with every key
  (`LAB-1, LAB-2, LAB-3 · title`). Its opening message asks the agent to read them all and write one plan that resolves
  them in the best order, then work through them in that order.
- **Agents keep each issue up to date.** Inside a session an agent can run `"$ONEROOF_ROOFD_BIN" issue KEY --state "In
  Progress"|"In Review" --comment "…"`; One Roof applies it to Linear with your key, only for that session's own issues
  and never to Done. A session on several issues no longer moves them all to In Progress at launch.

## 0.4.5 — Resources names every session (21 Oct 2026)

- **Resources names every session correctly** (LAB-517). A session whose agent had finished while its terminal stayed
  open showed under Other as `roof-…`, "not a One Roof row". It now stays in its window under its own name (status
  Exited), and its Resources tab in the plan panel shows the memory that terminal still holds.

## 0.4.4 — Resources: what One Roof uses (21 Oct 2026)

- **Resources: see what One Roof itself uses** (LAB-493). View › Resources (⇧⌘U, or Resources in the toolbar) shows
  One Roof's total memory and CPU with 10-minute charts, the Mac's memory, pressure and swap, the app and the roofd
  daemon, and every running session by window, heaviest first, with a bar against roofd's memory guard (warns at
  1 GB, ends the session at 2 GB). Click a session to go to it. The plan panel has a **Resources** tab for the
  selected session: memory and CPU now and over 10 minutes, the guard, and every process under it.

## 0.4.3 — roofd memory fix (21 Oct 2026)

- **roofd no longer eats the Mac's memory.** Each session's process kept every answer it gave the app, so a session
  open for a day grew to several GB and macOS froze. It now stays at a few MB, and as a safety net a session that
  passes 2 GB ends itself (noted in `roofd-memory.log` in roofd's folder) instead of taking the Mac down.
- **A session can work on several issues** (LAB-474). Add issue… (session menu, right-click, or the Ticket tab) adds
  an open issue or a new one at any point; the row shows `KEY +N`, the Ticket tab lists each one, and closing asks
  per issue. A commit that names an issue moves it to In Review on its own, once. If the agent is busy when you add
  one, the note waits and goes in as soon as it is back at its prompt.
- **New session no longer slides off the screen** (LAB-472): picking New bug made the bottom row too wide; it now
  wraps to two lines when it does not fit.

## 0.4.2 — a one-click session menu, and pasting images (21 Oct 2026)

- **The session menu is one click for everything.** Stickers are labels only, colours are swatches and emoji sit in the menu itself; the colourful menu has a row of buttons (Open, Next, Pin, Rename, Highlight) instead of tiles, and no Close.
- **Paste or drop screenshots into New session** (LAB-462): ⌘V or a drop attaches them as removable thumbnails; the opening message names them for the agent, and a new Linear issue gets them uploaded into its description.
- **A launched agent's terminal shows at once** (LAB-299), with a "Starting…" strip while your login shell and the agent start, instead of a blank pane for 2–3 s.

## 0.4.1 — closing things, and fixes (21 Oct 2026)

- **Closing a window works.** Tick "Yes, I'm sure" and press Close, and the window closes (it stayed open before).
- **An ✕ on every session row.** Point at a row (or select it) and click ✕: a running session asks first, then
  closes; a stopped one is removed, and File › Reopen Closed Session (⇧⌘T) brings it back.
- **Exited sessions look stopped.** Their rows are grey and faded until you point at or select them.
- **A second window no longer blinks** while attaching, and no longer shows the doors dialog on launch.
- **Sessions don't inherit self-test settings**, so One Roof opened from a terminal session starts normally.

## 0.4.0 — roofd, One Roof's own session manager (20 Oct 2026)

- **herdr is gone: nothing to install but your agents.** Sessions run in roofd, a small session manager inside the
  app. One terminal emulator end to end: real scrollback, native selection and copy, prompt marks, and keystroke echo
  about a hundred times faster than before.
- **Sessions outlive the app, and a crash costs only what it must.** Quit, update or reopen One Roof and every session
  comes back with its history; one session's crash never ends another.
- **Status from the agents themselves:** Claude's hooks, screen prompts and screen activity give Working, Needs you
  and Ready for all five agents, including first-run menus.
- **Tonight and Nightly run with the app closed** when scheduled runs are allowed; roofd sends the opening message once
  the agent is ready.
- **Steps you can rewind and explain.** The steps list at the top of a pane is capped at six (it scrolls); click a
  step to scroll the terminal back to it and read on, **Back to current** to return. The right panel's **Step review**
  has Claude's reading of the latest step (or the one you clicked): what was asked, what happened, decisions and risks.
  It is off until you switch it on in that box, since each reviewed step is one more model call.
- **Loops.** Repeat a session every 15 min to 4 h (right-click › Repeat, or When › Every): roofd launches it, or
  sends its message again when the agent waits, never mid-work, even with the app closed.
- **Paste images into a terminal.** ⌘V with a screenshot or copied image saves it and types its path, so the agent
  attaches it; files copied in Finder paste as full paths; images dragged in from a browser work too.
- **Linear projects, all of them.** One Roof reads every Linear project (code = the part of the name before " · ",
  like `ENG-CHECKOUT`; older `WS-` names still work), and "Workstream" is now called Project everywhere. The New work
  sheet has Team and Project pickers, tickets get Linear's Type label (Deliverable, Bug, Task, Spike, Decision), and
  a new project is created in Linear with its milestones before a Claude session sets up its docs and first tickets.
- **The New session sheet starts sessions on existing work.** ⌘N has **Team ▾ · Project ▾ · Issue ▾** pickers
  instead of kind tabs: pick an open issue and the session works on it; the **New issue** types and **New project…** are the
  last menu items, for work not in Linear yet. Status names are the same in the filter chips and the group headings
  (Needs you · Working · Ready · Idle · Exited, with meanings on hover), and the session shown in the terminal stands
  out in the sidebar with an accent outline and a left bar.
- Agents typed into a One Roof terminal still show as that agent. Agents started in other terminal apps are no longer
  listed; Copy attach opens any One Roof session from another terminal.

## 0.3.1 — signed and notarized

- **The app is signed with an Apple Developer ID and notarized by Apple.** It opens on first launch like any other
  app: no "cannot verify" warning, no Privacy & Security › Open Anyway step.

## 0.3.0 — first public release

- **One Roof app (macOS 14+, Apple silicon).** libghostty terminals on herdr sessions for Claude Code, Codex, Kimi,
  Gemini CLI and Antigravity; live status, stickers, grouping, Board and Launchpad; planned sessions; objectives that
  are planned by a visible planner session and run step by step after approval; seat capacity and agent routing with
  an optional on-device classifier; code review panel, split panes, roof windows; Learn with a narrated course.
- **First-run setup.** Choose your projects folder, shared folder and agentic-engineering folder; see which agents are
  installed and signed in. Everything is a setting; nothing assumes a particular workspace layout.
- **Agentic engineering starter set** (`agentic_engineering/`): 17 skills and 12 narrated lessons, bundled with the app.
- **The kit (`roof`).** One launch folder, one memory, one rulebook for every agent; `roof swarm` for parallel tasks in
  git worktrees with file claims, timeouts, retries and one-at-a-time merging.
- **Terminals:** drag to select, ⌘C / ⌘V, right-click Copy · Paste · Select All · Clear, drop a file to type its
  path; Option sends the mouse to the program. Checked before every release with `tools/terminal-basics.sh`.
- The app download is not yet signed with an Apple Developer ID: allow it once on first launch (macOS 15+: System Settings › Privacy & Security › Open Anyway; macOS 14: right-click › Open).

# Tools: where they sit in the studio, what a tool is, and its life

**Status:** ACCEPTED (lane recommendation; owner asked for it built, LAB-2963) · **Date:** 2026-12-10 · **Workstream:** LAB-ONEROOF-v2.2.0 (LAB-2980)

> **One line:** Tools is a BUILD place between Intake and Factory (⌃⌘L). A tool is anything a recipe block or an agent
> calls. It has one of six kinds, and every kind has the same contract file. A tool goes draft → tested → recorded →
> used. A write never runs without a confirm. The emulator answers any call that leaves the Mac from a recording, and
> never invents one.

## 1. Where Tools sits

Recipes (Factory) and agents (Agents) **use** tools, so tools come before them: **Intake → Tools → Factory → Agents →
Evals → Train**. Tools is a BUILD place in the rail with its own key, ⌃⌘L, which was free. It is not one of the
blueprint's six stages, so the 85 capabilities and the stage overlays stay as they are. Adding a blueprint stage is a
separate decision (follow-up).

## 2. What a tool is: six kinds

| Kind | What | Runs in Try a call |
|---|---|---|
| `code` | a script or function in the project (JSON on stdin, JSON on stdout), or a built-in read-only tool | for real when it reads at most; a write needs a confirm |
| `http` | one request to a fixed https:// (or localhost) address | with a confirm |
| `mcp` | a tool an MCP server offers, imported with its schema | with a confirm (it starts the server) |
| `connector-action` | a read or a write on an outside system through a Settings › Connectors connection | with a confirm; recorded |
| `human` | asks the person: `ask`, `confirm`, `choose`, `form`, `preview` | always (the answer is the person's) |
| `model` | a classifier or extractor offered as a tool | never here: the emulator answers it from recordings |

## 3. The contract (`tools/<id>.yaml`, schema `oneroof:tools@1`)

Every kind has the same fields: `id`, `name`, `version` (SemVer), `summary`, `kind`, `run` (per kind), `input` and
`output` (JSON Schemas), `side_effects` (none · read · write), `data_classes`, `permissions` (`callers`, `approval`:
none · confirm · gate), `cost` and `latency` classes, `tier` (L1 code · L2 a bounded outside call · L3 a model or a
person), `aliases` (old names that still resolve), and where its `fixtures` and `recordings` live.

Rules that the checks enforce (T1):
- A tool that writes needs `approval: confirm` or `gate`.
- `restricted` data never goes to a `model` or an `mcp` tool.
- An HTTP tool calls https:// or localhost only.
- A human tool names one of the five widgets.

## 4. Its life

1. **Draft.** The contract is written; the checks say what is missing.
2. **Tested.** `tools/fixtures/<id>.jsonl` holds input → expected output cases. A conformance run checks the contract,
   every fixture's input against the input schema, and every answer against the output schema and the expectation.
3. **Recorded.** A real call that worked is kept in `tools/recordings/<id>.jsonl`, keyed by its input. The emulator
   answers from it. With no recording, the block takes its fallback and says so (the same rule as model roles).
4. **Used.** A recipe role names it (`tool: <id>`) and an agent lists it (`tools: [...]`). The Tools place shows every
   use. Checks T2 and T3 catch a tool that is missing, a tool named by a typed command, and a role whose `tool` and
   `command` disagree.

## 5. Old values keep working

A role that runs `command: [tools/x.py]` still runs. The contract lists the command as an alias, and the catalog
resolves it. Once a project has contracts, the checks point each typed command at its tool id. Naming the tool in the
Factory inspector writes `tool:` and keeps `command:`, so engines that do not read `tool` yet run it unchanged.

## 6. Not decided here (follow-ups)

- Tools as a seventh blueprint stage with its own capabilities.
- The Agents › agent builder's slot picking from the catalog. Core support (`tools:` on agents, T2, Used by) is built.
  The builder view is shared with the agent-design lane.
- Human tools on hosted channels (chat, mail). Today they run in the Tools place's chat pane and in replays.

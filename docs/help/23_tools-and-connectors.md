# One Roof help: Tools and connectors

**Status:** LIVE (2.2.0) · **Date:** 2026-12-10

> **One line:** Tools (⌃⌘L, in BUILD between Intake and Factory) lists every tool a system's recipes and agents can call.
> Each tool has a contract, a safe way to try it, tests, and recordings for the emulator. Settings › Connectors holds
> the outside systems those tools reach.

## What a tool is

Anything a recipe block or an agent calls is a tool. There are six kinds:

- **Code:** a script in the project, or a built-in read-only tool such as List files or Read a file.
- **HTTP:** one request to a fixed address.
- **MCP:** a tool imported from an MCP server.
- **Connector action:** a read or a write through a Settings › Connectors connection.
- **Human / UI:** asks the person. It can ask a question, confirm an action, offer a choice, show a form, or show a preview.
- **Model:** a classifier or extractor offered as a tool.

Each project tool has a contract, `tools/<id>.yaml`. The contract gives:

- the input and output schemas
- side effects: none, read or write
- the data classes the tool may see
- who may call it, and whether a call needs a confirm or a gate
- cost and latency classes
- its tier: L1 code, L2 a bounded outside call, or L3 a model or a person
- its version
- `aliases`: older names that still resolve

The decision record is `docs/decisions/20261210_11_tools-place-and-what-a-tool-is.md`.

## The Tools place

| Tab | What |
|---|---|
| **Catalog** | The tools come in four groups: This project, Built in, MCP servers, Connectors. Each tool has an inspector: its contract, **Used by** (the recipe blocks and agents that call it, with any still named by a typed command marked), its test result, and **Try a call**. |
| **Tests** | Every project tool's fixtures (`tools/fixtures/<id>.jsonl`, input → expected). A safe tool runs for real; any other tool answers from its recordings. A fixture with neither fails. **Run and record** keeps each passing real answer as a recording. |
| **MCP servers** | The MCP servers this Mac's agents already know (Claude Code's `~/.claude.json`, Codex's `~/.codex/config.toml`, the project's `.mcp.json`) and the MCP connections in Settings › Connectors. **Import tools** starts the server, asks for its tools (`initialize` and `tools/list`), keeps them with their schemas, and stops it. |
| **Conversations** | Conversation designs (`conversations/<id>.yaml`): a task done by talking. **Replay** runs it with recorded user turns (`conversations/recordings/<id>.jsonl`). |

**Try a call.** The input starts as the tool's first fixture. Choose **For real** or **On the emulator (recordings)**
and press **Run**. What happens depends on the tool:

- **Safe tools run on click.** These are built-in and project code tools that read at most.
- **Everything else asks you to confirm first:** a write, an HTTP call, an MCP tool, or a connector action.
- **A human tool shows the chat pane.** You answer as the person would, and your answer is checked against the
  tool's output schema.
- **Every answer is checked against the contract.** Connector-action and MCP answers that keep it are recorded for
  the emulator.

## Factory blocks pick tools

A code block's inspector in the Factory Designer has a **Tool** box. Pick the tool from the catalog. Nothing is typed
by hand. The box shows the tool's contract and warns when the tool does not promise the block's outputs. The pick is
written on the block's role as `tool: <id>`. An older `command` stays next to it as its alias, so the block still runs
the same way. A block that still runs a typed command shows what that command resolves to, with **Name the tool**.

The project checks have a **Tools** group:

- **T1:** every contract is valid.
- **T2:** every tool a block or an agent names is in the catalog, by its id.
- **T3:** a role's `tool` and `command` agree.

## On the emulator

A block that names a tool behaves like this on the emulator:

- **Code** runs for real, as a command block always has.
- **A human tool** answers from the case's recorded user turn, or else waits for a person.
- **Any other kind** answers from the tool's recordings, keyed by its input. If there is no recording, the block takes
  its fallback, as a model role does. Nothing is invented.

## The worked example: the renewals desk

The Vendor renewals example (in the source tree at `examples/vendor-renewals`; since 2.2.1 also in the app, under
DESIGNING) has five tools with contracts, fixtures and recordings:

- **split-schedule, price-schedule and renewal-decision:** the recipe's three code blocks.
- **rekey-recordings:** a maintenance script. It needs a gate.
- **register-decision:** a write. It needs a confirm.

The recipe's blocks and the agents name them by id. It also has a conversation, **Renew by chat**: choose a renewal,
look up its vendor, ask for a note, confirm, then register. Replay it with the person saying yes (it registers, from
the recording) or no (it stops at the confirm).

## Settings › Connectors

Settings › Connectors holds the connection to an outside system:

- the account and scopes
- the secret, **by reference only**: `keychain:`, `gh-cli:`, `oneroof-linear:`, `vault:`, or `none`
- the health, read by **Test**
- where it may be used: `*`, or project folder names

The starter set is Gmail, Google Calendar, Google Drive, Slack, Linear, GitHub, Postgres, SQLite and HTTP, plus the
example MCP server:

- **GitHub** uses the GitHub CLI's sign-in (`gh auth login`). One Roof keeps no copy.
- **Linear** uses the key in Settings › Linear.
- **SQLite** opens the example database read-only.
- **HTTP** calls a base address.
- **Slack** needs a bot token. Pasted into **Authorise**, it goes straight to the Keychain.
- **Gmail, Calendar and Drive** need an OAuth client of your own. Until then they say **not connected**.

Each connection's actions appear in Tools as `<connection>.<action>`.

The hosted model connections and the agents' accounts are listed at the foot, read-only. They are still managed in
Settings › Hosted and Settings › Seats & accounts.

Ship › Connectors names a Settings connection. A connector's `connection: <id>` in `ship/connectors.yaml`, or the
connection its kind implies, is shown in its inspector. A connector that also holds its own key is flagged, so there
is one credential, not two. The decision record is `docs/decisions/20261210_12_connectors-settings-tools-ship.md`.

## Files

- **Per project:** `tools/*.yaml`, `tools/fixtures/`, `tools/recordings/` and `conversations/`.
- **Per Mac, in One Roof's data folder:** `connections.yaml`, `tools-mcp/<server>.json` (imported MCP tools), and
  `tool-recordings/` (recordings for a read-only reference).

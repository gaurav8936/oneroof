# Connectors: the connection in Settings, the actions in Tools, the deploy mapping in Ship

**Status:** ACCEPTED (owner: "go with your recommendation", LAB-2964) · **Date:** 2026-12-10 · **Workstream:** LAB-ONEROOF-v2.2.0 (LAB-2987)

> **One line:** A connector is split by what it is. **Settings › Connectors** holds the connection: who we are
> connected to, the account, the scopes, the secret by reference, the health, and where it may be used. **Tools** holds
> the actions, each one a tool of kind `connector-action`. **Ship › Connectors** holds the deploy mapping, which names a
> Settings connection. There is one record and one credential, shown in three views.

## Decisions

| # | Decision |
|---|---|
| C1 | The connection is per Mac, like accounts: `connections.yaml` in One Roof's data folder (`ONEROOF_CONNECTIONS` overrides), schema `oneroof:connections@1`. It is set once and used by any project its `allowed` list names (`*` means everywhere). |
| C2 | A secret is **always a reference**: `keychain:<item>` (One Roof's Keychain items, service "One Roof connectors"), `gh-cli:` (the GitHub CLI's own sign-in), `oneroof-linear:` (the key in Settings › Linear), `vault:`, or `none`. A value is refused on save (C14's rule). A token the person pastes goes straight to the Keychain. One Roof never writes a secret to a file. |
| C3 | The existing connections are **folded in, not copied**. The hosted model connections (Settings › Hosted) and the agents' accounts (Settings › Seats & accounts) are listed read-only, managed where they live. |
| C4 | **MCP servers count as connectors** (`mcp-stdio`, `mcp-http`). Their discovery is read-only: initialize and tools/list. |
| C5 | The starter set to test with is Gmail, Google Calendar, Google Drive, Slack, Linear, GitHub, Postgres, SQLite and HTTP (plus the example MCP server). These are tested for real where a credential can be used without One Roof holding it: GitHub through `gh`, SQLite opened read-only, plain HTTP, Linear through Settings › Linear's key, and Slack with a pasted bot token. Google needs an OAuth client of your own, so until one exists its three connectors say **not connected**. They are never shown green. |
| C6 | Each connection's actions are tools: `<connection>.<action>`, with a contract, `side_effects`, and `approval: confirm` for writes. Every real call that works is **recorded** for the emulator. |
| C7 | A connector in `ship/connectors.yaml` names its connection (`connection: <id>`), or the connection its kind implies (`linear` → the Linear connection). A connector that names a connection and also holds its own `key` is a duplicate credential, and Ship › Connectors flags it. |
| C8 | Ship › Targets (LAB-3019) is unchanged: a target's adapter config lives with the system it deploys to. |

## Why not a Connectors place

The connection is config, set once per Mac, like an account. The capability is a tool that recipes and agents use. A
separate place would duplicate one of the two, so connectors get no place of their own.

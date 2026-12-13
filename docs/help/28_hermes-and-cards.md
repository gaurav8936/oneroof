# Hermes and Inbox cards

**Status:** POC (ONR-HERMES-POC) · **Date:** 2026-12-13 · **Workstream:** ONR-HERMES-POC

> **One line:** Hermes Agent, an agent that does things (reads the web, writes files, plans), runs as a One Roof
> session. Every action with consequences is a card in your Inbox, and your model spend has a daily cap. Any agent
> can also hand you a command as a one-tap Shell card instead of text to paste.

## Start Hermes

In any terminal inside One Roof (or any terminal on this Mac):

```
roof hermes
```

A new session named **Hermes** opens with the badge **HM**. Type a request in it, as you would to any agent. Hermes
answers in the session; its tool steps show as `▸` lines; after each turn a line shows the time, the model calls,
the tokens and the cost, with today's total against the cap.

`roof hermes --profile NAME` uses another profile; `--cwd DIR` sets its working folder (inside ~/Projects).

## What Hermes can and can't do

- **Tools:** web search and page reading, reading and writing files, a to-do list. That is all.
- **No terminal.** Hermes runs its own shell commands without asking, so One Roof doesn't give it one.
- **No keys.** Hermes never sees your model key or anything from your shell. It gets a local address and a throwaway
  token; One Roof holds the key.
- **Every consequence asks.** Writing a file, sending, spending, changing an account: each is a card in the Inbox.

## Cards

A card shows what the agent wants to do, why, and the details (the file and its content, the command, the message).
You answer **Allow once** or **Deny**, on the Mac, the iPhone or the iPad. There is no "always": each card is one
decision. No answer in 30 minutes means no.

| Card | What it means |
|---|---|
| **Files** | Writes, edits or deletes a file |
| **Shell** | Runs a command on your Mac |
| **Send** | Sends something to someone outside One Roof |
| **Spend** | Spends money |
| **Account** | Changes an account |
| **Unknown** | An action One Roof can't classify, so it asks |

## Shell cards from any agent

When an agent in One Roof (Claude Code, Codex, …) needs a command only you may run, it can send it as a Shell card
instead of asking you to paste `! bash …`:

```
roof ask --title "Merge PR 12 as admin" --why "all checks are green" --script scratchpad/merge.sh
```

The card shows the script. **Allow once** and One Roof runs it once, as you, in that session's folder, and only if
the script is exactly the one you saw (it is fingerprinted when the card is made). The output goes back to the agent,
which carries on. **Deny** and the agent is told no.

This is **off by default**. Turn it on in **Settings › Permissions › Shell cards**; it applies to sessions started
after you change it. Off, nothing changes: `roof ask --script` is refused and agents hand you commands as text.
Scripts must be inside ~/Projects and may not contain a key.

## Money

The daily cap per profile is **$2** by default. At the cap, Hermes's next model call is refused with a plain message,
and it stops and tells you. Every call is in the profile's ledger with its tokens and cost; `/cost` in the session
shows today's total.

## Receipts

Every card (asked, answered, by whom, where), every tool step and every model call is written to
`~/Library/Application Support/One Roof/receipts/<date>.jsonl`.

## The profile

`~/Library/Application Support/One Roof/agents/hermes/<profile>/profile.json`, written with defaults on first start:
the model and its provider, the file that holds the key, the price list used when the provider reports no cost, the
daily cap and the tools. Hermes's own memory and sessions are in `home/` next to it.

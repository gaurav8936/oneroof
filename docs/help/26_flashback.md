# Flashback: since yesterday

Home › **Flashback** answers one question each morning: *since yesterday, what did we do, ship and learn, and where did the process drift?* It covers every agent session on this Mac (Claude Code, Codex, Kimi), the commits in your projects folder, releases, loop runs, handoffs, gotchas and memory notes.

## Where it shows

- **Home › Front page** opens with a **Since yesterday** card: the counts (sessions, commits, shipped, loop runs), three headlines, drift in red when any was found, and the top thing learned. **Open Flashback** opens the full page.
- **Home › Flashback** (the mode switch at the top right of Home) is the full page. The left column has **Did**, **Shipped** and **Changes in flight**. The right column has **Drift**, **Agents learned**, **Loops learned**, **Getting better at** and **Questions for you**.

Each line has small links under it. Click one to open its source:

| Link | Opens |
|---|---|
| A session (`Claude · 1a2b3c4d`) | The session in Sessions when One Roof started it; otherwise its transcript file in Finder |
| `commit abc1234` · `tag v1.2.0` | The commit or release on the repo's web remote |
| An issue key | The issue in Linear |
| `run <loop>` | That loop in Loops |
| A file, handoff, gotcha or memory note | The file in the viewer |

When there is more than one digest, the **Day** picker shows earlier days.

## How it is made

A nightly run builds each digest at 05:00. The page only reads the digest file, so it opens at once and never calls a model.

1. **Session archive.** One Roof reads the agents' own transcript files every 15 minutes. It reads them only; it never moves or changes them. Each session is kept as one row in `~/Library/Application Support/One Roof/flashback/archive.sqlite`. The row holds where the transcript is (a pointer, not a copy), the first ask, the tickets it named, its tokens, the repo, and the files it wrote (paths only). Secrets (API keys, tokens, passwords in URLs, private keys, emails) are redacted before anything is stored. A session stays in the archive after its transcript rotates away.
2. **Nightly digest.** The **flashback-nightly** loop runs `oneroof-flashback digest` at 05:00. It reads the last 24 hours: sessions, commits in every repo under your projects folder, release tags, loop runs from the outcome ledger, handoffs, gotchas, memory notes, and Linear moves when Linear is connected. It writes `flashback/digest/<date>.json`. It is deterministic: every line comes from a fact and links to it.
3. **Drift.** Rules in `flashback/rules.json` check the day's work. The file is written on first run, and you can edit it. The rules flag:
   - a docs folder outside the 13-folder vocabulary
   - an ad-hoc notes folder inside docs, such as `research_notes`
   - a commit whose subject has no `KEY · [code]`
   - a committed `scratchpad/` file
   - an added Actions workflow
   - a release tagged with no CHANGELOG entry
   - a repo whose push remote is outside your list

   The remote rule is off until you list your allowed remotes under `remotes`. When One Roof can tell which session made a folder, the finding names that agent and session.
4. **Learnings ledger.** Gotchas, memory notes and failed loop runs go into `flashback/learnings.json`. The same lesson written on another day, in other words, counts as one entry. One Roof counts the days it came up. When a rule is broken on two days, it becomes a proposal under **Getting better at**. A proposal is only shown to you; One Roof never writes a rule by itself.

## Run it now

- **Build now** on the Flashback page or the card runs the same digest in the app.
- **Loops › flashback-nightly › Run now** runs it through roofd within 30 seconds.
- In a terminal: `"/Applications/One Roof.app/Contents/MacOS/oneroof-flashback" digest`. The tool also has `show` to print the newest digest, `ingest` to archive sessions only, and `golden` to run the golden days.

## Cost

The digest is built from facts and costs nothing. An optional model summary has a hard cap of $0.25 a night: a call that would go over the cap never starts. The summary is not connected yet, so the page says "Model summary off". Token totals come from the transcripts. A dollar figure appears only when a session's model has a list price, and it is always marked as an estimate.

## Privacy

Everything stays on this Mac: the archive, the digests, the ledger and the rules. Nothing is uploaded. The golden days that test the digest are made up. They use no real sessions, repos or names.

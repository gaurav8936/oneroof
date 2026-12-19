# One Roof keeps no skills of its own: every skill is a card in labs-agentic-engineering

**Date:** 2026-12-19 · **Status:** accepted (owner, 2026-12-19: "yes, consolidate everything into the Agentic Engineering repo") · **Issues:** ONR-203 (done), ONR-204 (narration), ONR-206 (kit tests), ONR-202 (last-call-and-continue)

> **One line:** skills are authored in one place, `labs/labs-agentic-engineering/content/cards/<track>/<slug>/`; One Roof's four skills moved there as workspace Command cards, the code they call stays in One Roof (`bridge/`), and `ae init` links them into all 15 agent skills folders.

## Context

The workspace rule (since September) is that a skill has one source. Over December four One Roof skills grew outside it:

| Skill | Was in | Reached |
|---|---|---|
| `oneroof-dev-release`, `oneroof-prod-release` | `_common/skills/` | Claude, Codex, `~/.agents`, Antigravity; not Gemini's or Kimi's own folders, not the workers |
| `oneroof-session`, `schedule-session` | `labs/oneroof/skills/` (linked by `roof sync-skills`) | Claude and Codex only; GLM (OpenCode) and Antigravity could not see them |

Two Codex homes were also stale (41 skills instead of 47), and the note `roof sync-skills` writes into each skills folder (`README-NOT-CANONICAL.md`) said skills come from `labs/oneroof/skills`, which was wrong for 47 of 51.

## How skills are defined and distributed (as of this decision)

- **Source:** `labs/labs-agentic-engineering/content/cards/<track>/<slug>/` holds `SKILL.md`, `spec.json`, `video.yaml`, the page and narration. `skills/` in that repo is only a link to `content/cards`. `content/catalog.json` is the generated map.
- **Kinds:** every card has `kind:`. Commands and Automatic cards are installed as skills; Rules are rendered into the always-on `AGENTS.md` / `CLAUDE.md`; Lessons open through `/learn`. Workspace-only Commands carry `scope: workspace`.
- **Install:** `python3 -m ae init --yes` (folders per agent in `ae/agents.py`) or `make sync` (`scripts/sync-skills.py`):
  - Claude: each Claude home's `skills/` (`~/.claude`, `~/.claude-2`, `~/.claude-max-1…4`)
  - Codex, Gemini CLI, Kimi, OpenCode, Goose: the shared `~/.agents/skills`
  - Antigravity: `~/.gemini/antigravity-cli/skills`
  - also `~/.codex`, `~/.codex-account1/2`, `~/.gemini/config`, `~/.kimi-code`, `~/.ao-worker`, `~/.nightly-worker`
- **Repo skills:** an agent working inside a repo also loads that repo's `.claude/skills` (Claude Code, and OpenCode through its Claude compatibility). That is how a GLM session inside another team's repo sees that team's own skills; they are theirs, not ours.

## Decision

1. The four skills are cards: `content/cards/ship/oneroof-dev-release`, `ship/oneroof-prod-release`, `rhythms/oneroof-session`, `rhythms/schedule-session` (`kind: Command`, `scope: workspace`, `runtime: [interactive]`). Their instructions are unchanged; each gained three worked examples, a video, a spec and a page.
2. **Code that talks to the One Roof app stays in One Roof.** `skills/schedule-session/schedule.py` became `bridge/schedule_session.py` (next to `macrequests.py`); the card calls it by its full path. The card holds instructions only.
3. `_common/skills/` and `labs/oneroof/skills/` are gone. `roof install` skips its skills step (the folder no longer exists); `roof sync-skills` stays as a general tool for other folders (the adding-an-agent runbook).
4. One Roof's Foundations check already reads the repo's install list, so it now covers these four as well.

## What changed (commits)

| Repo | Commit | What |
|---|---|---|
| labs-agentic-engineering | `1736915b` | the four cards, catalog, `kit/skills` links |
| labs/oneroof | `2dee1382` | scheduler moved to `bridge/schedule_session.py`, tests repointed (7/7), `skills/` removed, `bin/roof` note, docs |
| _common | `1441dd1` | `_common/skills` removed; `CLAUDE.md`/`AGENTS.md` Skills paragraph; the 2026-09-29 skills architecture doc marked replaced |

Installed with `scripts/sync-skills.py` (28 linked, 8 repointed) and `ae init --blocks skills --pack workspace --yes` (16 written, after removing 4 links that still pointed at `_common/skills`).

## Evidence

- All 15 agent skills folders: 51 skills each, all from the repo, 0 links to the old folders, the four One Roof skills present in every one (checked 2026-12-19).
- `make catalog` + the card, video, audio, catalog and reader checks pass (242 cards; worked examples 68/68 Commands and Rules).
- `bridge/tests/test_schedule_session.py`: 7 passed against the moved script.

## Open items

- **ONR-204 · narration:** the four cards landed with `"audio": "pending ONR-204"` (owner: land without audio for now) because the personal OpenAI key is at its enforced $20 spend limit. About $0.08 is needed; then generate, remove the marks.
- **ONR-206 · kit tests:** 31 tests in `make check-kit` (hooks, hookspath, loops, handoff) fail on this Mac, on the untouched checkout too: unrelated to this change.
- **Repo-level copies:** `agencium/agencium-app/.claude/skills` still holds its own copies (`last-call`, `casebook` …); removing them changes that repo, so it is a separate item.
- **ONR-202 · last-call-and-continue:** to be written as a card in `content/cards/rhythms/`, with its One Roof side (`session.continue`) in the app.

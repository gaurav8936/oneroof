# Codex counts as ready while it updates itself, so its opening message is typed into nothing

**Status:** gotcha · **Date:** 2026-12-13 · **Workstream:** ONR-19

> **One line:** Before 7ffa4290, roofd called an agent ready once it had printed something and then gone quiet for 1 s. Codex prints "Updating Codex via `npm install -g @openai/codex`…" and goes quiet while npm runs, so the review prompt was typed during the update and lost. Separately, an Enter sent 0.15 s after a 3 KB burst was taken as a new line, not a submit.

- **Symptom:** a reviewer (or any Codex session started with an opening message) sits idle with its prompt half-visible ("Rules:" and a cursor) until someone presses Enter. The prompt can appear twice, because the old retry typed it again after 45 s.
- **Evidence:** roofd `events.jsonl` for `roof-4b56f040`: idle at +2 s, working only at +104 s, when the owner pressed Enter. The round 2 screen showed the prompt echoed under the npm update line.
- **Fix (7ffa4290, ONR-19 step A):** Codex is ready only once its input box shows (`› …` or `? for shortcuts`). The opening goes in as one bracketed paste, Enter waits 0.5–3 s depending on length, and a retry presses Enter only while the text is still in the input box.
- **Still worth doing:** turn off Codex's update check at startup in the Codex config, so a session doesn't wait on npm every time it starts.

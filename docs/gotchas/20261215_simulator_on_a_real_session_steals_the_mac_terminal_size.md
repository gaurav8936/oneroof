# A simulator test on a real session makes the Mac's terminal flash

**Symptom:** while the simulator battery ran, the owner's own Antigravity session on the Mac shrank and grew.

**Why:** size follows the typist. A phone (simulator) that opens a live session and sends input takes the size,
exactly like the real iPhone. The app also remembered the Terminals tab, so the test opened real sessions.

**Rule:**
- Test only on throwaway sessions (`roof-sb*`, created by the battery).
- Select the tab explicitly.
- Guard on the nav-bar title before any gesture.
- See runbook 20261215_01.

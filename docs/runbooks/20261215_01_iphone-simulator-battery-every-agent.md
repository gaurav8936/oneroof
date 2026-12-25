# iPhone simulator battery: every agent, before any iPhone push (ONR-52)

Owner rule (2026-12-14): after the Antigravity flashing regression, an iPhone change that touches the live terminal,
sizing or history is certified by this battery on the simulator **before** it is pushed.

## Run
```bash
cd ~/Projects/labs/oneroof
python3.11 ios/Tests/sim-battery.py                 # all agents: claude codex agy kimi shell
python3.11 ios/Tests/sim-battery.py agy --no-build  # one agent, reuse the last build
DEVICE="iPhone 17" python3.11 ios/Tests/sim-battery.py   # pick the simulator
python3.11 -m unittest discover -s ios/Tests -p "test_sim_battery_judge.py"   # the verdict rules (14 tests)
```
Exit 0 only when every agent is PASS **and** the session-list check is PASS (no family on the Mac = INCOMPLETE = fail).
Output: `ios/build/sim-battery/<device>/summary.md`, screenshots, `sizes-<agent>.json` (size history + Mac key times).

## What it does
- Creates a **throwaway** session per agent through roofd (`create` with `kind` + an opening prompt, id prefix `roof-sb`).
  Never opens your real sessions: the test checks the nav-bar title "ONR-52 battery: <agent> (throwaway)" and stops if
  it does not match. The helper hides `roof-sb*` rows from the watch list.
- A Mac stand-in attaches at 169x72, answers terminal queries and presses a key every 12 s.
- A passive watcher records every size change; `judge_sizes` passes only if:
  1. the watcher stayed connected;
  2. the phone took the size;
  3. a Mac key came after the take;
  4. the size went back to the Mac and the phone never retook it.
- XCUITest (scheme `OneRoofSimBattery` only; the `OneRoofPhone` scheme has no test action) opens, scrolls, flicks, uses
  Read from newest, checks ownership and the review-family strip.

## Machine rules
One simulator only; check swap first; timebox (~30 min for the whole battery); `xcrun simctl shutdown all` when done.
Gemini is out of scope (owner 2026-12-14).
Not yet done: an iPad run (`DEVICE` = an iPad simulator).

Gotchas: `docs/gotchas/20261215_*`.

# What the agent can and cannot run on this Mac

Owner, 2026-12-12: full authority for the agent to run the upgrade, test and publish lanes end to end. This page lists what still stops it, and why. These are hard limits (macOS, Apple, GitHub, safety rules). They are not caution.

## Runs on its own (no owner step)

- Build, sign with the Developer ID, notarize (App Store Connect API key in `~/.config/oneroof/sign.env`), staple, install, launch, verify.
- Woodpecker pipelines through the API (owner never runs CI by hand).
- Unit tests, gesture journeys that use only in-app events (`SelfTestGestures`), perf A/B.
- `gh release create`, Linear, Slack DMs to the owner, cicd-trace runs for the download pages.
- Clearing a cicd-trace lock that is provably stale (the holder process is gone). **Owner authorised 2026-12-12** as part of full authority. The agent still prints the lock's trace id and dead pid before it clears it.

## Needs the owner, and why

| Blocker | Why the agent cannot do it | Owner step | How often |
|---|---|---|---|
| **macOS privacy permissions** (Accessibility, Screen Recording, Input Monitoring) for the app the agent runs in | Only a person can grant them in System Settings. Agents may not approve permission prompts or weaken security settings. | System Settings › Privacy & Security › Accessibility: turn on One Roof (and Terminal/iTerm if used). Real drag-and-drop and real mouse-wheel tests need this (LAB-3107). | Once. It survives upgrades because the Developer ID stays the same. |
| **`sudo` / admin password** | The agent never types passwords. | Only for one-time setup (e.g. `chflags`). No lane needs it. | Rare |
| **Keychain "allow" prompt** | Clicking Allow on a security prompt is the owner's call. | Click "Always Allow" once for `codesign` on the Developer ID key. | Once |
| **`gh pr merge --admin`** (bypass branch protection) | Blocked for agents by rule. Needed only when Mac CI is down (LAB-3111). | Run the merge script the agent writes. | Only during a CI outage. Lane 2 split makes this rarer. |
| **AWS secrets (Veylan)** | Agents never create secrets. | Run the script the agent writes. | Per new secret |
| **Pushing Veylan code** | The local Veylan clones have push disabled on purpose. Veylan content goes only to Veylan repos. | Decide per PR. | Per PR |
| **Apple ID / App Store Connect web steps** (TestFlight review submit) | Credentials and terms acceptance are the owner's. | Click Submit. | iPad/iPhone only |
| **Spend** (OpenRouter credits, new paid runners) | Money moves only on the owner's word. | Top up or approve. | As needed |

## Limits that are machine, not permission

- **One Mac.** The Mac CI agent, the build, the gate and the owner's work all share this machine. Fleet-guard caps parallel lanes. A second Mac CI runner is LAB-3115.
- **Apple notarization time** is outside our control (5–30 min). The upgrade lane skips it. Only publish waits for it.
- **Reboots** stop background agents and the local Veylan stack. After a reboot: `start.sh` for Veylan, `oneroof-install.sh --check` for One Roof.

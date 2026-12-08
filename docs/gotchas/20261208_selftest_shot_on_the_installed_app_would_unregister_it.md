# selftest-shot.sh pointed at the installed app would unregister it from Launch Services

**Found:** 2026-12-08 · **Project:** LAB-ONEROOF-IPAD (LAB-2854) · **Applies to:** `app/scripts/selftest-shot.sh`, `ONEROOF_SHOT_APP`

**Symptom (avoided):** to screenshot every Mac place from the release the owner runs, the natural move is `ONEROOF_SHOT_APP="/Applications/One Roof.app" bash app/scripts/selftest-shot.sh …`.

**Why it is wrong:** after each capture the script runs `lsregister -u "$BUNDLE"` (so launchd does not start roofd from a test build) and `stop-test-roofd.sh "$(dirname "$BUNDLE")"`. With the installed app as the bundle, that unregisters `/Applications/One Roof.app` from Launch Services, and launchd resolves the roofd background item by bundle id.

**Do instead:** capture from an APFS clone of the installed app: `cp -Rc "/Applications/One Roof.app" <scratch>/shotapp/` (instant, no extra disk), then `ONEROOF_SHOT_APP=<scratch>/shotapp/One Roof.app`. That is how `design/screens/20261207_mac-2.1.3-every-place-for-ipad/` was made.

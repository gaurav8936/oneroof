# One Roof: split "upgrade my Mac" from "test" and "publish"

**Status:** Shipped (One Roof 2.2.4) · **Date:** 2026-12-12 · **Project:** LAB-ONEROOF-v2.2.4

> **One line:** Splits One Roof shipping into three independent lanes (local `<15 min` dev upgrade, background full tree gate, owner-triggered public publish) codified as two simple skills: `oneroof-dev-release` and `oneroof-prod-release` (auto Minor/Major).

Owner request, 2026-12-12. Follows the release cycle-time RCA (`docs/reports/20261211_release-cycle-time-rca/`), opportunities 1, 2, 3 and 7. **Proven end-to-end across `2.2.4-dev.1` → `2.2.4-dev.7` → public `2.2.4` (7/7 verified 2026-12-13).**

## BLUF

Today one script does everything in a fixed order: merge to main → Mac CI → gate → notarize → GitHub release → install on this Mac → download pages. The owner waits 2.5–3.5 h (median) for a change to reach their Mac.

The new model splits that into **three separate lanes**. Each starts on its own and none waits on the next:

| Lane | What it does | Who starts it | When | Target time |
|---|---|---|---|---|
| **1 · Upgrade** | Build from the live branch, sign with the same Developer ID, smoke test, install to /Applications, prove it runs. No notarization, no CI wait, no gate, no public anything. | The agent, whenever a fix is ready | Any time (the "batch to 17:00" rule is for *public* releases) | **under 15 min** from change to running on this Mac |
| **2 · Test** | The full Mac CI suite + perf gate on the same source tree, in the background. Results attach to that tree. | Automatic after an upgrade (or nightly) | Off the critical path | ~50 min, nobody waits for it |
| **3 · Publish** | Lift → develop → main, notarize, GitHub release, GitHub Pages + zibajoon.com/oneroof download links, release notes, announcements. | **Only when the owner says "publish X"** | Chosen releases only, not every upgrade | Unattended once started |

Not every upgrade becomes a public release. Several upgrades can roll up into one publish.

## What each lane must guarantee

**Upgrade (local)**
- Version string marks it as a dev build: `2.2.4-dev.<n>+<short sha>`. The About box and `oneroof-install.sh --check` both show it, so it is never mistaken for a public release.
- Signed with the release Developer ID. Same designated requirement, so Keychain items and macOS privacy permissions (Accessibility, Screen Recording) survive the swap. Not quarantined, so Gatekeeper does not demand notarization.
- Smoke before install: unit tests for touched modules + the gesture journeys for touched surfaces (`SelfTestGestures`). Perf is skipped here.
- Install with a `--local` mode of `oneroof-install.sh`: `codesign --verify --deep --strict` + Team ID check instead of `spctl --assess`. Same "quit old, replace, launch, prove the running version" steps.
- Keep the previous app for one-command rollback (`oneroof-rollback.sh`).
- Every upgrade is recorded: version, sha, tree, time per step → `scratchpad/upgrades/<version>.json` and a Linear comment.

**Test**
- Runs on the exact tree that was installed. "Once per tree": a tree that passed is never tested again on develop/main pushes (`tools/ci/mac-scope.py` fix, LAB-3115).
- Perf gates only when perf-relevant paths changed, and only on an A/B-confirmed regression over 25 % (LAB-3116).
- A failure files a Bug in Linear against the dev version and tells the owner on Slack. It does not roll back the Mac on its own.

**Publish**
- Only a version whose tree already passed lane 2.
- Takes one or more installed dev versions, bumps to the public number (e.g. 2.2.4), runs the existing lift → develop → main path, notarizes, creates the GitHub release, updates both download pages, sends notifications.
- The Mac already runs that tree, so publish ends with `oneroof-install.sh --check` only (it may reinstall the notarized copy of the same tree, which is a no-op for the owner).

## Scripts & Skills (Shipped 2026-12-12 / 2026-12-13)

| Artifact | Lane | Notes |
|---|---|---|
| `_common/scripts/release/oneroof-upgrade.sh` | 1 | warm build tree per branch, sign (`--sign-only`), smoke, `oneroof-install.sh --local`, timing record |
| `_common/scripts/release/oneroof-install.sh --local <app>` | 1 | `codesign` + Team ID check instead of `spctl` |
| `_common/scripts/release/oneroof-test-tree.sh` | 2 | runs the Mac suite for an installed tree in the background, records `PASS`/`FAIL` in `tested-trees/<tree>.json` |
| `_common/scripts/release/oneroof-publish.sh <version>` | 3 | wraps `oneroof-release-fast.sh`, refuses a tree without Lane 2 PASS, owner-triggered (`--owner-confirmed`) |
| `_common/skills/oneroof-dev-release/SKILL.md` | 1 + 2 | owner-facing **"dev release"** skill (local `<15 min` + background Stage 2) |
| `_common/skills/oneroof-prod-release/SKILL.md` | 3 | owner-facing **"prod release"** skill — auto-classifies Minor vs Major (`oneroof-classify-release.sh`), prints declared type before running, proves 7/7 |
| `_common/docs/runbooks/20261213_01_one-roof-dev-and-prod-releases.md` | All | canonical runbook linked from `READ-FIRST.md` §9 with bare-`"release"` disambiguation rule |

## First dry run: zoom on every chart (2.2.4-dev)

The owner's test case. The Workbench "Designing" graph toolbar has `−` `+` `Fit` `100%` and mouse-scroll zoom. Several other panels with charts (e.g. Agents) have neither. Expected: **`−` / `+` and mouse-scroll (and pinch) zoom on every chart in the app.**

Inventory: `inventory-chart-zoom.md` in this folder.

Dry-run steps and what we measure:
1. Fix: one shared zoom wrapper (`−` `+` `Fit` `100%`, scroll + pinch) applied to every chart surface in the inventory.
2. Gesture journeys: one per surface (scroll-zoom and `+`/`−` change the scale; Fit restores).
3. `oneroof-upgrade.sh` → installed as `2.2.4-dev.1`. Record time per step. **Pass = change → running on this Mac in under 15 min.**
4. Lane 2 runs in the background on that tree; result recorded.
5. **No publish.** The owner decides later whether 2.2.4 goes public.

## Tracking

Linear: see `LAB-ONEROOF-v2.2.4` (dry run) and the upgrade/test/publish issues listed in `NOTES.md` once filed. Builds on LAB-3113 (spike), LAB-3114 (local install), LAB-3115 (CI off critical path), LAB-3116 (perf gate scope).

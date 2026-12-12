# One Roof release cycle time: change → installed on this Mac (RCA)

**Date:** 2026-12-11 · **Scope:** 23 releases, 2.0.7 (19 Nov) to 2.2.3 (11 Dec, still running) · **Linear:** LAB-ONEROOF-v2.2.3 · **Author:** Claude (read-only analysis; no script changed, no release run)

## BLUF

- **Median 2.4 h, p90 10 h** from the first release action to "installed on this Mac" (22 finished releases). Since 2.1.0 (6 Dec) the median is **3.6 h**.
- **The long pole is waiting for Mac CI before develop → main.** It is 62 % of all release time (median 76 min, p90 7.5 h). Since 6 Dec it is about 110 min every time, even when nothing fails.
- **Why:** the Mac CI suite grew from about 5 min to about 50 min on 6 Dec. It runs on *this* Mac, one pipeline at a time. The same tree runs the full suite up to 3 times (lift PR, develop push, main push). develop → main waits for two of them in a row.
- **Notarization is not the long pole.** Submit → published is 5.6 min median (p90 6.8 min). Today was the exception: 25 min (2.2.2) and 26+ min (2.2.3).
- **The perf gate never passed.** It failed in 10 of 10 gate runs with perf since 2.1.7. Every release since 2.1.7 (7 of 7) shipped on an override. Functional and suite tests passed in 9 of those 10 runs.
- **Fastest fix:** a local dev install. Build, sign with the same Developer ID, install. No notarization, no CI wait, no gate. Target: **change → installed in under 15 min**. The public release runs later, on its own, unattended.

![Stages per release](chart-1-stages-per-release.png)

![Total per release](chart-2-total-over-time.png)

## How it was measured

Every release has five timestamps. Each comes from a log or an API, never from memory.

| Point | Source |
|---|---|
| Start | First lift PR `createdAt` (`gh pr list`), or the first `start` line in `scratchpad/release-<v>/timing.tsv` if earlier |
| Last lift | `createdAt` of the last lift PR for that version (fix-up lifts included) |
| Main | develop → main PR `mergedAt` (= GitHub release `createdAt`, the target commit's time) |
| Notary submit | `xcrun notarytool history` (App Store Connect key from `sign.env`; it worked from this shell) |
| Published | GitHub release `publishedAt` (`gh release list`) |
| Installed | `released` line in `timing.tsv` (install runs inside it). Before the fast script: published + 0.7 min (the median install gap in the fast-era logs). Linear where it records the time (2.1.2 at 19:05, 2.1.7 at 22:19). |

The five stages in the charts are the gaps between those points:

1. **Lift + re-lifts:** start → last lift PR. Grows when a lift fails and a fix is lifted again.
2. **Mac CI wait → main:** last lift → develop → main merged. Mac CI, queueing, owner waits, overnight.
3. **Gate tail, overrides, waits, build + sign:** main → notary submit.
4. **Notarize + publish:** notary submit → GitHub release published (includes staple, zip, checksum, `spctl`).
5. **Install:** published → installed.

Mac CI run times come from the public Woodpecker API (`ci.zibajoon.com/api/repos/6/pipelines/<n>`, workflow `test-mac`). Gate run times come from `scratchpad/test-runs/<v>-gate-*` (folder name = start, last file = end). Machine load comes from the fleet-guard line in each release log and from `machine-context.jsonl` in each gate run.

## Findings

| # | Finding | Number | Source |
|---|---|---|---|
| 1 | Start → installed | median 146 min, p90 598 min (n = 22) | `releases.csv` |
| 2 | Since 2.1.0 | median 214 min (n = 12) | `releases.csv` |
| 3 | Mac CI wait → main is the largest stage | 62 % of all time; median 76 min, p90 451 min | `releases.csv` |
| 4 | develop → main waits ~110 min even when green | 2.1.2: 107 · 2.1.3: 115 · 2.1.4: 114 · 2.1.5: 101 · 2.1.9: 99 min | PRs [#426](https://github.com/gaurav8936/oneroof/pull/426), [#430](https://github.com/gaurav8936/oneroof/pull/430), [#434](https://github.com/gaurav8936/oneroof/pull/434), [#438](https://github.com/gaurav8936/oneroof/pull/438), [#453](https://github.com/gaurav8936/oneroof/pull/453) |
| 5 | Mac suite grew ~10× on 6 Dec | `test-mac` 5–7 min (4–5 Dec) → 49–58 min (from 6 Dec) | Woodpecker pipelines 1484–1522 vs 1529 onward |
| 6 | Mac CI runs on this Mac, one at a time | `labels: platform: darwin`, local backend; queue of 100–115 min on the develop → main PR = two serial ~50 min runs | `.woodpecker/test-mac.yaml`; pipelines 1624/1625/1626, 1639/1640/1641 |
| 7 | "Once per tree" does not skip the push runs | 2.1.9: one tree ran the full suite 3 times (PR 1697 47 min, develop push 1698 52 min, main push 1701 54 min) | Woodpecker 1697, 1698, 1701 |
| 8 | Mac CI per release (fast era) | 3–7 full runs, 81–332 min of Mac time per release | `fast_era_resources.csv` |
| 9 | Re-lifts are the second cost | 21 % of all time, 30 % since 2.1.0. 2.2.0 needed 5 lifts (5.2 h) | PRs #458, #460–#463 |
| 10 | Perf gate fails on a busy Mac, every time | 10 of 10 perf runs failed (2.1.7–2.2.3); functional + suite passed in 9 of 10 | `scratchpad/test-runs/*-gate-*/oneroof-test.log` |
| 11 | Every fast-era release needed an override | 7 of 7 (2.1.7–2.2.3) | `ship-override.sh`, `finish-2.2.3.sh`, release logs |
| 12 | Release script restarted often | 2.1.9: 5 runs · 2.2.0: 12 runs · 2.2.1: 4 · 2.2.3: 4 | `release-<v>.log`, `timing.tsv` `start` lines |
| 13 | Notarization is short and steady | 5.6 min median, p90 6.8 min. Outliers today: 24.8 min (2.2.2), >26 min (2.2.3) | `notarization.csv` |
| 14 | Install is fast but can fail | 0.7 min median. 2.1.7's install failed (frozen app): +81 min until installed | `release-chain-20261209-217c.log`, Linear LAB-ONEROOF-v2.1.7 |
| 15 | The Mac was always over budget at release start | fleet-guard REFUSED 7 of 7 fast-era starts: swap 2.7–16.3 GB, load5 12–163. The script only warns | release logs (`⚠ Mac busy`) |
| 16 | Candidate builds are slow under load | 22.6 min (2.1.8), 30.5 min (2.2.2), ~18 min (2.2.3) against a 4–6 min budget | `release-2.1.8/minor/timing.tsv`, `release-2.2.2/preamble/timing.tsv` |
| 17 | Overnight and owner waits | 2.0.10 (13.0 h), 2.0.11 (10.2 h), 2.1.0 (7.5 h), 2.1.1 (4.0 h), 2.1.8 (7.4 h) in stage 2 | PRs #381, #385, #416, #421, #448 |
| 18 | Mac CI outage blocks the release | 2.2.3: the Mac agent's tunnel timed out from ~13:25 (LAB-3111); develop → main needed the owner's admin merge at 22:23 | `release-2.2.3/finish-2.2.3.sh`, pipeline 1819 still pending |
| 19 | Best case shows what is possible | 2.0.13 in 45 min and 2.0.14 in 52 min, when Mac CI took 5 min | `releases.csv` |

### Per release (minutes)

| Release | Total | Long pole | Lift + re-lifts | Mac CI → main | Gate tail / waits / sign | Notarize + publish | Install |
|---|---|---|---|---|---|---|---|
| 2.0.7 | 101 | gate tail | 2 | 27 | 65 | 6 | 1 |
| 2.0.8 | 98 | gate tail | 36 | 17 | 37 | 7 | 1 |
| 2.0.9.1 | 159 | re-lifts | 82 | 21 | 49 | 6 | 1 |
| 2.0.10 | 791 | Mac CI → main (overnight) | 0 | 780 | 3 | 7 | 1 |
| 2.0.11 | 623 | Mac CI → main (overnight) | 0 | 613 | 4 | 6 | 1 |
| 2.0.12 | 72 | Mac CI → main | 25 | 34 | 7 | 5 | 1 |
| 2.0.13 | 45 | Mac CI → main | 0 | 28 | 12 | 5 | 1 |
| 2.0.14 | 52 | Mac CI → main | 0 | 37 | 10 | 5 | 1 |
| 2.0.15 | 310 | gate tail (4 h) | 31 | 27 | 246 | 6 | 1 |
| 2.0.16 | 98 | Mac CI → main | 32 | 56 | 3 | 5 | 1 |
| 2.1.0 | 602 | Mac CI → main | 105 | 452 | 38 | 6 | 1 |
| 2.1.1 | 480 | Mac CI → main | 234 | 238 | 3 | 5 | 1 |
| 2.1.2 | 117 | Mac CI → main | 0 | 107 | 3 | 6 | 1 |
| 2.1.3 | 181 | Mac CI → main | 0 | 115 | 59 | 6 | 1 |
| 2.1.4 | 122 | Mac CI → main | 0 | 114 | 3 | 5 | 1 |
| 2.1.5 | 121 | Mac CI → main | 0 | 101 | 13 | 6 | 1 |
| 2.1.7 | 247 | re-lifts + failed install | 91 | 3 | 67 | 6 | 81 |
| 2.1.8 | 561 | Mac CI → main (parked overnight) | 111 | 441 | 3 | 6 | 1 |
| 2.1.9 | 293 | Mac CI → main | 99 | 151 | 37 | 5 | 1 |
| 2.2.0 | 380 | re-lifts (5 lifts) | 310 | 51 | 12 | 5 | 1 |
| 2.2.1 | 73 | re-lifts | 37 | 3 | 27 | 6 | 1 |
| 2.2.2 | 133 | Mac CI → main | 0 | 96 | 12 | 25 | 1 |
| 2.2.3 | ≥284 (running) | Mac CI → main (outage) | 95 | 161 | 3 | >26 | – |

Stage medians across the 22 finished releases: lift 28 · Mac CI → main 76 · gate tail 12 · notarize 5.6 · install 0.7 min.

### Waiting versus working

In a typical fast-era release (2.1.9), the real work is about 70 min of machine time: one candidate build (~20 min), one gate (~50 min, in parallel with CI), sign + notarize + install (8 min). The release took 293 min. The rest was waiting: Mac CI queued behind itself (6 full runs, 301 min of Mac time for 2 trees), two gate reruns that failed on perf only, and a resume with an override.

## Why the long pole is long

1. **The Mac suite is 50 min.** It was 5 min until 5 Dec. Trials and canvas checks (`swift run oneroof-trials`, `oneroof-check`) run after a full `swift test` build in a fresh CI workspace.
2. **One agent, on this Mac.** The Woodpecker agent runs one pipeline at a time on the owner's Mac. A release queues behind its own earlier runs.
3. **The same tree is tested up to three times.** `tools/ci/mac-scope.py` should skip a tree that already passed. It did not skip the develop and main push runs in 2.1.4, 2.1.5, 2.1.9 and 2.2.0 (pipelines 1625, 1627, 1640, 1643, 1698, 1701, 1704, 1707, 1744, 1747).
4. **It fights the gate for the same CPU.** The gate's perf suite runs at the same time as a 50 min Swift build and test. Perf then fails, and the release needs an override (findings 10, 11, 15).
5. **Nothing reaches the Mac before all of it is done.** `oneroof-install.sh` is called only at the end of `oneroof-build-and-release.sh`, after `gh release create`. Before that, the build needs main merged, a gate PASS (or an override) for main's tree, and notarization. `oneroof-install.sh` also refuses any app that `spctl --assess` does not accept as notarized.

## Opportunities, ranked

Savings are per release, against the median of 146 min (214 min since 2.1.0). "Est." = estimated from the data above, not yet measured.

| Rank | Idea | Saves | Risk | Notes |
|---|---|---|---|---|
| 1 | **(a) Local dev install path.** Build from live, sign with the same Developer ID, install to /Applications, launch-check. No notarization, no CI, no gate. The public release follows later, decoupled. | Change → installed drops from 146–214 min to **est. 10–15 min** | Medium. The build is untested by CI. Mitigate with a 3–5 min smoke (unit tests for touched modules + smoke journey) and `oneroof-rollback.sh`. | See § Fast path. Gatekeeper checks notarization only for quarantined (downloaded) apps; a local build is not quarantined. Signing with the same Developer ID keeps the designated requirement, so Keychain items and privacy permissions stay granted. |
| 2 | **(e) Take Mac CI off the critical path.** Fix the "once per tree" skip for develop/main pushes. Let develop → main merge when the tree already passed. Move the Mac agent off the owner's Mac (or a second agent). | **est. 50–100 min** (one or two 50 min runs), plus fewer perf false failures | Low for the skip fix. Medium for a new runner (cost, setup). | Today's outage (LAB-3111) also needed an owner admin merge. A second agent removes that single point of failure. |
| 3 | **(c) Shrink the gate.** Perf blocks only when perf-relevant paths changed, and only on an A/B-confirmed regression over 25 %. Full perf runs nightly on what shipped (runbook N1). | **est. 30–60 min** (removes the 1–2 gate reruns per release) and the owner override step | Low. Perf has failed 10 of 10 on load, not on code (2.1.8 case study). | The owner's 11 Dec rule already says this. Code it so no override is needed. |
| 4 | **(g) Resource budget during a release.** Make fleet-guard's REFUSE pause other lanes, simulators and Spotlight on the repo, or wait, instead of only warning. | est. 10–30 min (fewer reruns, faster builds) | Low | 7 of 7 starts were over budget. Builds ran 3–5× their budget. |
| 5 | **(d) Incremental builds.** Keep one warm build tree per branch for the candidate. Cache `.build` for Mac CI. | est. 10–20 min of build | Low–medium (a stale cache). Clean build nightly. | `package-app.sh` keeps `.build` but rebuilds from a fresh `git archive` copy; CI starts from a fresh workspace. |
| 6 | **(b) Notarize after install.** Install the signed candidate first, notarize and publish afterwards. | 5–6 min median; 25+ min on a slow Apple day (2.2.2, 2.2.3) | Low. Notarization still blocks the public download. | Folded into (a). |
| 7 | **(f) Tiers.** Local (this Mac, minutes) · Patch (public; smoke + targeted A/B, full gate overnight) · Minor/major (full gate). | Combines 1–3 | Low | The minor-release runbook (20261210_01) is most of the Patch tier. Its fast-script patch is not applied yet. |
| 8 | **Test before the lift.** Run the targeted tests on live before lifting, so a fix-up lift is rare. | est. 30–60 min when it hits (re-lifts are 21–30 % of time) | Low | 2.2.0 lifted 5 times. |

## Proposed fast path

**Local (this Mac only), target under 15 min, any time the owner asks:**

1. Build the app incrementally from `ganarasi/live` in a kept build tree (est. 3–8 min warm; measure it first).
2. Sign it with the same Developer ID identity as releases (`tools/sign-and-notarize.sh` without the notary step). About 1 min.
3. Smoke: unit tests for touched modules plus the smoke journey (est. 3–5 min). Skip perf.
4. Install with a local mode of `oneroof-install.sh`: check `codesign --verify --deep --strict` and the Team ID instead of `spctl --assess`. Keep the "quit the old app, replace, launch, prove it runs" steps. About 1 min.
5. Mark it as a dev build in the version string (for example `2.2.4-dev+<sha>`), so it is never mistaken for a public release.

**Public release, decoupled and unattended:** the existing fast or minor path, on the tested tree, batched for the 17:00 window. It needs no owner step once (c) and (e) land.

What has to change (not done here; this report changes no script):

- `oneroof-install.sh`: a `--local <app>` mode that does not require notarization.
- A `oneroof-dev-install.sh` that runs steps 1–5.
- `mac-scope.py`: find out why develop/main push runs do not skip a tested tree.
- The gate: perf non-blocking unless perf-relevant files changed.

## Data files

- `releases.csv`: one row per release, every timestamp, the five stages, PR numbers and the source of "installed".
- `fast_era_resources.csv`: 2.1.7–2.2.3 script runs, gate runs and results, Mac CI runs and minutes, machine load, owner steps.
- `notarization.csv`: notary submit and GitHub publish times per release.
- `build_data.py`, `build_charts.py`: rebuild the CSV and the charts (`uv run --with matplotlib python3 build_charts.py`).

## Sources

- Release logs: `labs/oneroof/scratchpad/release-2.1.9*.log`, `release-2.2.0*.log`, `release-2.2.2*.log`, `release-2.2.3*.log`, `release-chain-20261209*.log`, `release-2.2.1/run*.log`.
- Stage times: `labs/oneroof/scratchpad/release-<v>/timing.tsv` (2.1.7–2.2.3), `release-2.1.8/minor/timing.tsv`, `release-2.2.2/preamble/timing.tsv`.
- Gate runs: `labs/oneroof/scratchpad/test-runs/<v>-gate-*/oneroof-test.log` and `machine-context.jsonl`.
- GitHub: `gh pr list --repo gaurav8936/oneroof` (PRs #364–#479), `gh release list` (v2.0.7–v2.2.2).
- Apple: `xcrun notarytool history` (93 submissions; 31 since 1 Nov).
- Woodpecker: `https://ci.zibajoon.com/api/repos/6/pipelines` (pipelines 1484–1822, 4–11 Dec; older pipelines were not in the 300 returned).
- Linear: LAB-ONEROOF-v2.1.2, v2.1.7 project updates (install times).
- Scripts read: `_common/scripts/release/oneroof-release-fast.sh`, `oneroof-build-and-release.sh`, `oneroof-install.sh`, `oneroof-release-minor.sh`, `oneroof-preamble.sh`; `labs/oneroof/tools/package-app.sh`, `tools/ci/mac-scope.py`, `.woodpecker/test-mac.yaml`.

## Limits

- Before 2.1.7 there is no `timing.tsv`, so "installed" is published + 0.7 min. That gap was 0.65–0.8 min in all five fast-era logs.
- Stage 1 starts at the first lift. Work before the lift (coding, the owner's QA, the 17:00 batching rule) is not counted.
- Woodpecker data covers 4–11 Dec only, so the Mac CI analysis covers 2.0.13 onward.
- 2.2.3 was still notarizing at 22:52. Its total is a lower bound.

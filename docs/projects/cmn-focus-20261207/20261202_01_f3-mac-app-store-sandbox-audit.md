# F3 · One Roof on the Mac App Store: sandbox audit and the path to a listing

**Status:** DESIGN DRAFT · **Date:** 2026-12-02 · **Project:** CMN-FOCUS-20261207 · **Owner:** gaurav · **Linear:** LAB-2358 · **Read with:** [One Roof on every device](../../strategy/20261202_01_one-roof-on-every-device.md)

> **One line:** the full One Roof cannot run inside the App Sandbox: every process it starts, roofd included, would inherit the sandbox. So the App Store app should be a sandboxed One Roof that drives the unsandboxed engine (roofd and the agents, installed from today's notarized download) through one local bridge, the same bridge the iPhone and iPad app uses.

## 1. Why the sandbox matters (Apple's rules, checked 2026-12-02)

| Fact | Source |
|---|---|
| Mac App Store apps "must be appropriately sandboxed"; no installing code in shared locations; no code at login without consent; no processes that keep running after quit without consent; no downloading code that changes the app; no root | [App Review Guidelines 2.4.5](https://developer.apple.com/app-store/review/guidelines/) |
| **Every executable** in a Mac App Store app must carry `com.apple.security.app-sandbox`; an embedded helper tool is signed with exactly `app-sandbox` + `inherit` and runs inside the app's sandbox | [Embedding a helper tool in a sandboxed app](https://developer.apple.com/documentation/xcode/embedding-a-helper-tool-in-a-sandboxed-app) · [forum 680212](https://developer.apple.com/forums/thread/680212) |
| Child processes (e.g. `/bin/sh`) inherit the parent's sandbox | same article |
| SMAppService launch agents are fine for Mac App Store apps **but must be sandboxed**; since macOS 14.2 the target must be sandboxed if the main app is | [forum 750484 / Service Management tag](https://developer.apple.com/forums/tags/servicemanagement) (Apple DTS answers; forum, not the guideline itself) |
| Temporary-exception entitlements still work but "any use of them is carefully examined by App Review, with the typical result being rejection" | [forum 776609 and related DTS posts](https://developer.apple.com/forums/thread/776609) |

**What this means for One Roof:** there is no "unsandboxed helper inside the App Store app". roofd, its session holders, every shell and every agent CLI it starts would all run in the sandbox.

**Unverified:** whether a sandboxed client app that needs a separately installed, free engine to do its main job passes review (precedents exist for apps that pair with a separately installed server; Apple judges case by case). Section 4 designs for that risk.

## 2. What the sandbox blocks today (from the code)

Paths are under `labs/oneroof/app/`. Effort: S under a day · M 1–3 days · L more.

| # | Capability | Where | What the sandbox does | Sandbox-compatible route | Effort |
|---|---|---|---|---|---|
| 1 | **Terminal sessions: shells and agent CLIs** (claude, codex, kimi…) | libghostty surface `Sources/OneRoof/Ghostty/TerminalSurfaceView.swift:80` (`cfg.command`); roofd spawns session holders `roofd/Sources/roofd/Daemon.swift:212` (`posix_spawn`) | children inherit the sandbox: agents cannot read `~/.claude`, `~/.ssh`, `~/.config`, cannot run git push with the owner's keys or write outside granted folders, cannot run Homebrew tools | **Run them in the external engine** (roofd from the notarized download), not in the App Store app | — (by design) |
| 2 | **roofd as a launch agent** | `Sources/OneRoof/RoofdService.swift:11` (SMAppService), `Resources/io.github.gaurav8936.oneroof.roofd.plist` (KeepAlive, AbandonProcessGroup) | an embedded agent must be sandboxed, so an embedded roofd = row 1 again; KeepAlive sessions that outlive the app need explicit consent (2.4.5) | App Store build **does not embed roofd**; it connects to the engine's roofd | S |
| 3 | **launchctl calls** | `RoofdService.swift:64,83` | spawning `/bin/launchctl` from the sandbox to inspect or boot out another job is not allowed in practice | drop in the App Store build; ask the engine over the bridge instead | S |
| 4 | **Unix socket to roofd** | client `Sources/OneRoofCore/RoofdRuntime.swift:40`; server path `roofd/Sources/roofd/Wire.swift:201` (`~/Library/Application Support/One Roof/roofd/roofd.sock`) | the socket lives outside the app's container; connecting needs a temporary exception (rejection risk) | engine also listens on an **App Group container** socket (`group.NP93NS36XB.oneroof`) or on `127.0.0.1` with a token (`network.client`) — the same bridge F1 uses | M |
| 5 | **Home-folder paths** | `NSHomeDirectory()` / `~/` in **43 files**; `~/.claude` in **54 files**; `Projects` in **49 files** (e.g. `Sources/OneRoofCore/Workspace.swift:32`) | in the sandbox `NSHomeDirectory()` returns the app's container, so every path quietly points at an empty folder | `~/Projects`: the owner picks the folder once → security-scoped bookmark (`files.user-selected.read-write` + `files.bookmarks.app-scope`); `~/.claude` and other dot-folders: read through the engine, not directly | L |
| 6 | **Running tools with `Process()`** | `Sources/OneRoofCore/Foundations.swift:52` (shared `run`, used by ~20 files: git status/diff, workspace search, loops, interim brief), `GitStatus.swift:40`, `LoopStore.swift:259`, `LoopLedger.swift:387`, `LoopsV7Landing.swift:462`, `Evals.swift:37`, `LocalModel.swift:134`, `AppModel+Steps.swift:57`, `EvalsSetupSheet.swift:680`, `RoofdService.swift:90` | system tools in `/usr/bin` can run, but sandboxed and limited to granted folders; Homebrew tools (`/opt/homebrew/bin`, `Workspace.swift:302`, `AEConfig.swift:173`) are outside the sandbox | route through the engine (one `exec` call on the bridge) or hide the feature in the App Store build | M |
| 7 | **Local model (llama-server)** | `Sources/OneRoofCore/LocalModel.swift:94` (Homebrew binary) | cannot start a Homebrew binary | the engine starts it; app talks to `127.0.0.1` (`network.client`) | S |
| 8 | **Evals setup** (python venv, uv, docker; Hugging Face downloads) | `Sources/OneRoofCore/Evals.swift:24,57`, `Sources/OneRoof/UI/Evals/EvalsSetupSheet.swift:680` | running pip/uv = downloading code (2.4.5 rejection risk) and Homebrew/docker are outside the sandbox | engine-only feature | S (hide) |
| 9 | **Apple Events to browsers** ("Show tab names") | entitlement `Resources/OneRoof.entitlements`; `Sources/OneRoof/UI/MacAppsView.swift:879`, `Sources/OneRoofCore/BrowserTabs.swift:68` | needs `com.apple.security.automation.apple-events` plus `scripting-targets` or a temporary exception per browser | keep, with `com.apple.security.scripting-targets` where the browser publishes them; else drop the feature in the App Store build | S |
| 10 | **Keychain (Hugging Face token)** | `Sources/OneRoof/UI/Evals/EvalsHuggingFace.swift:189-214` | allowed; items move to the app's own keychain group | no change | — |
| 11 | **Network calls** (Linear, hosted connections, blog) | `URLSession` in 7 files | needs `com.apple.security.network.client` | add the entitlement | S |
| 12 | **Opening files and URLs** | `NSWorkspace.shared.open` in 15 files | allowed for URLs; files only inside granted folders | follows row 5 | S |
| 13 | **Packaging** | `app/scripts/bundle.sh:99` (ad-hoc `codesign --deep`), SwiftPM, no Xcode project | App Store needs Apple Distribution signing, an embedded provisioning profile, an installer package signed with a Mac Installer Distribution certificate, uploaded with Apple's tools | a second packaging script, `scripts/bundle-mas.sh`, next to today's (the notarized build stays untouched) | M |

**In one line:** rows 1–2 are the core of One Roof and cannot be sandboxed; rows 3–8 follow from them; rows 9–13 are ordinary App Store work.

## 3. Options

| Option | What ships on the App Store | Feature loss | Review risk | Effort |
|---|---|---|---|---|
| **A · Everything sandboxed** | One Roof with sessions running sandboxed agents | very high: agents cannot use the owner's credentials, keys or tools; most loops, evals and git flows break | medium | L, and the result is not the product |
| **B · Sandboxed client + free engine (recommended)** | One Roof's full interface, sandboxed; sessions, agents, loops and the local model run in **One Roof Engine** (today's notarized download: roofd + agent runtime), reached through the local bridge | almost none once the engine is installed; without it the app offers the read-only parts (Learn, Linear, blog, help) and a one-click "Get the engine" | medium: app needs a separate free download for its main job (unverified, case by case) | M–L |
| **C · Temporary exceptions** | One Roof with sandbox exceptions for home-folder reads, the socket and Homebrew paths | low | **high**: Apple says exceptions are typically rejected | M |

## 4. Recommended path: B, built on the F1 bridge

```
App Store "One Roof" (sandboxed)        iPhone / iPad app (F1)
          │  App Group socket                │  Tailscale
          └───────────────┬──────────────────┘
                  roof-bridge (engine)
                          │
            roofd · session holders · agent CLIs · loops · llama-server
            (One Roof Engine: notarized download, unsandboxed, as today)
```

- **One bridge, two clients.** The bridge the iPhone app needs (six roofd calls: list, info, read, input, signal, close) is the same one the App Store Mac app needs, plus `exec` for git/search and a file read for dot-folders. Build it once (F1), and F3 becomes mostly packaging.
- **Review strategy for the risk in §1:** the App Store app must be useful on its own (Learn, Linear projects view, blog, help, read-only Projects with a user-picked folder), say plainly in the description and review notes that sessions need the free One Roof Engine, and never download or install the engine itself (the owner downloads it from the site, 2.4.5).
- **Fallback if review rejects B:** ship the iPhone/iPad app (F1) to the App Store and keep the Mac app notarized, as in the strategy doc; nothing built for B is wasted, because the bridge serves F1.

## 5. Step plan

| Step | Who | Detail |
|---|---|---|
| 1 | agent | **Build switch:** an `ONEROOF_MAS` flag in the app: no embedded roofd, no launchctl, engine-only features hidden (rows 2, 3, 6–8), paths from a bookmark (row 5) |
| 2 | agent | **Bridge (shared with F1):** roof-bridge in the engine, App Group socket + `127.0.0.1` token; app's roofd client points at it |
| 3 | agent | **Entitlements file `OneRoof-MAS.entitlements`:** `app-sandbox`, `network.client`, `files.user-selected.read-write`, `files.bookmarks.app-scope`, `application-groups` (`NP93NS36XB.group.oneroof` form to confirm), `automation.apple-events` + `scripting-targets` |
| 4 | agent | **`scripts/bundle-mas.sh`:** SwiftPM release build → bundle → sign with Apple Distribution + entitlements + embedded provisioning profile → `productbuild` signed with Mac Installer Distribution. Today's `bundle.sh` and the notarized release stay as they are |
| 5 | **owner** | **Developer site (team `NP93NS36XB`):** register the App ID. Decide: reuse `io.github.gaurav8936.oneroof` (the notarized app's id) or a new id such as `io.github.gaurav8936.oneroof.mas`. Recommendation: **a new id** so the two editions never collide on one Mac. Enable App Groups |
| 6 | **owner** | **Certificates:** create Apple Distribution and Mac Installer Distribution certificates (Xcode › Settings › Accounts › Manage Certificates), or approve the agent creating them with the API key |
| 7 | agent | **Provisioning profile:** Mac App Store profile for the App ID (API key can create it) |
| 8 | **owner** | **App Store Connect record:** New App → macOS → name, bundle id, SKU (e.g. `oneroof-mac-1`). The App Store Connect API cannot create an app record (unverified for 2026; it could not in earlier API versions), so this is a click |
| 9 | agent | **Upload to TestFlight for Mac** (Transporter or `xcrun altool`/`notarytool`-style upload with the API key), internal testing on this Mac |
| 10 | agent + owner | **Listing + review notes:** description, privacy answers, screenshots, a note explaining the engine; owner approves, then submits |

## 6. What the owner does by hand

1. Pick the bundle id (recommended: a new `…oneroof.mas` id).
2. Create the two distribution certificates (or OK the agent doing it).
3. Create the App Store Connect app record.
4. Approve the listing and the review note about the engine, then press Submit.

## 7. Not done in this step

- **No sandboxed build was tried.** A fresh worktree has no `Vendor/GhosttyKit.xcframework` (gitignored, 135 MB), and launching a sandboxed copy on this Mac would re-register the shared roofd login item the owner's live One Roof uses. The first build belongs after step 1, with `ONEROOF_BUNDLE_OUT` and a separate bundle id.
- No signing, upload or App Store Connect change.

## 8. Open questions for the owner

1. Is "App Store app + free One Roof Engine download" acceptable as the shape of the listing?
2. New bundle id for the App Store edition (recommended) or the existing one?
3. Price: free, or paid on the App Store with the engine free?

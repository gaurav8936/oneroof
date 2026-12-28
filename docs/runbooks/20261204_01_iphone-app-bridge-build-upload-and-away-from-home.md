# One Roof for iPhone: bridge, pairing, build, TestFlight and the away-from-home check

Project CMN-FOCUS-20261207, initiative F1 (LAB-2356). The iPhone app shows the sessions on the owner's Mac, starts new ones and answers them. It talks to **roof-bridge** on the Mac, never to a server.

## Pieces

| Piece | Where | What it does |
|---|---|---|
| roofd viewer role | `app/roofd/Sources/roofd/Holder.swift` (One Roof 2.0.11+) | A second screen for a session. While the phone watches, the session takes the phone's size; the Mac's size comes back when the phone leaves. Sessions started before 2.0.11 can't take a viewer, so the phone shows them as text. |
| roof-bridge | `bridge/roof_bridge.py`, installed by `bridge/install.sh` into `~/Library/Application Support/One Roof/bridge/` (launchd agent `io.github.gaurav8936.oneroof.bridge`, port 3972) | HTTP and WebSocket front for roofd, protected by a bearer token (`~/.config/oneroof/bridge-token`). From 0.3.0, `/api/hello` returns the Mac's current addresses. |
| Pairing | `bridge/pair.sh` (a QR code, or `--link`) | `oneroof://pair?hosts=<name>.local,<LAN IP>,<Tailscale IP>&token=…&name=…` |
| iPhone app | `ios/` (xcodegen `project.yml`, SwiftUI, SwiftTerm pinned to 1.18.0) | Sessions list, new session, and a session as a live terminal, or as text with a reply box for sessions started before 2.0.11. |
| Tailscale | Mac 100.124.216.125, iPhone 100.121.173.70 | The away-from-home route. |

## Update the bridge

```sh
bash ~/Projects/labs/oneroof/bridge/install.sh     # the owner runs it (classifier-blocked for agents)
curl -s localhost:3972/health                      # {"ok": true, "name": "roof-bridge", "version": "0.3.0"}
```

## Dev release: one command to TestFlight (ONR-37, 14 Dec)

```sh
bash ~/Projects/labs/oneroof/ios/dev-release.sh   # committed live branch (<you>/live) → archive → upload → waits for TestFlight
```

Builds from `git archive <you>/live` (never dirty files) with a fresh build number (not committed), signs with the
local Apple Distribution certificate and the three App Store profiles (`ios/asc-profiles.py`; gotcha
`20261214_iphone_upload_fails_cloud_signing_permission_on_a_new_mac.md`), uploads with the API key and polls
App Store Connect until the build is VALID, then DMs the owner. Log and history: `~/.local/state/oneroof-ios/`.
The App Store release (notes, screenshots, submit for review) is a separate, later prod step.

## Build and upload a new iPhone version (by hand, older way)

1. In `ios/project.yml`, raise `MARKETING_VERSION` and set `CURRENT_PROJECT_VERSION` to `$(date +%Y%m%d%H%M)`, then run `xcodegen`.
2. Archive:
   ```sh
   cd ios && PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofPhone \
     -configuration Release -destination 'generic/platform=iOS' -clonedSourcePackagesDirPath build/spm \
     -archivePath build/release/OneRoof-$B.xcarchive -allowProvisioningUpdates archive
   ```
3. Check the shipped Info.plist: under `NSAppTransportSecurity` it must have **only** `NSAllowsArbitraryLoads` (see the gotcha `20261204_iphone_app_cannot_reach_tailscale_address_when_ats_allows_local_networking.md`).
4. Upload:
   - Try `xcodebuild -exportArchive … -exportOptionsPlist build/release/ExportOptions.plist -allowProvisioningUpdates`.
   - If it fails with "Failed to Use Accounts" (gotcha `20261203_…`), run `open build/release/OneRoof-$B.xcarchive`. The owner then clicks Distribute App → App Store Connect → Upload.
5. TestFlight: the app is "One Roof Sessions" (6842314793). The internal group "Owner" gets every build automatically and the owner taps Update. Processing takes 5–15 minutes.

## Away-from-home check (Wi-Fi off)

1. On the phone, Tailscale is Connected and both devices are green.
2. The app's sessions list loads. Settings shows the One Roof and Bridge versions, not "—".
3. `grep 100.121 ~/Library/Application\ Support/One\ Roof/bridge/bridge.log | tail` shows the phone's requests. Without that line, the test did **not** go over Tailscale.
4. If the app fails, open `http://100.124.216.125:3972/health` in Safari on the phone. If Safari works, the problem is in the app; if not, it's the network (see the gotcha).

## Versions so far

| iPhone | Date | What |
|---|---|---|
| 0.1.0 / 0.2.0 | 2 Dec | Pair, list, start, reply, quick keys; live terminal |
| 0.2.1 | 3 Dec | Text view no longer near-empty |
| 0.3.0 | 4 Dec | All addresses at once (LAB-2503); a live session is the terminal only, typed into directly; text size menu (Aa), default 13 pt (LAB-2504) |
| 0.3.1 | 4 Dec | Plain http to the Tailscale address (the ATS fix): the actual cellular fix |

## Put a TestFlight build up for App Store review (iPhone + iPad, one app)

One Roof Sessions is one universal App Store app: one submission covers iPhone and iPad. Added 2026-12-27 (1.5.1).

1. **Key.** App Store writes need an **App Manager** Team key; the notary key (Developer role) answers 403
   "The API key in use does not allow this request". One-time owner setup:
   `bash ios/asc-manager-key.sh <path>/AuthKey_<KEYID>.p8` (the file name must carry the key id).
2. **Mac first.** The iOS build's "needs Mac x.y.z" must already be public (`oneroof-release-verify.sh <x.y.z>` 7/7).
3. **Prepare** (creates the version, What's New, listing, review notes, age rating, attaches the build):
   `python3 ios/appstore-submit.py --build <n> --notes-file ios/release-notes/<v>-app-store.txt --listing ios/appstore/listing.md --web-access yes --prepare`
4. **Screenshots** (6.9" iPhone 1320×2868, 13" iPad 2064×2752; take them from Try the demo):
   `python3 ios/asc-screenshots.py upload --display-type APP_IPHONE_67 --dir <dir>/iphone --replace --submit`, then
   `--display-type APP_IPAD_PRO_3GEN_129 --dir <dir>/iPad`. Check with `python3 ios/asc-screenshots.py list --version <v>`.
5. **Submit:** step 3 with `--submit` instead of `--prepare` → `WAITING_FOR_REVIEW`; release type "after approval",
   so it goes live by itself once Apple approves. On a rejection, read the note in App Store Connect, fix, run step 5 again.

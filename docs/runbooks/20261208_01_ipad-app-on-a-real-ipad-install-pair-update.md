# One Roof for iPad on a real iPad: install, pair, update

**Status:** ACTIVE · **Date:** 2026-12-08 · **Workstream:** LAB-ONEROOF-IPAD · **Linear:** LAB-2859, LAB-2865

> **One line:** put One Roof (since v7 one universal app, target OneRoofPhone, LAB-2877) on the owner's iPad straight from this Mac, with no TestFlight: Developer Mode once, a signed build installed with `devicectl`, paired with its own key; then reinstall each new version the same way.

## The owner's iPad (as of 2026-12-08)

| | |
|---|---|
| Device | G's iPad · iPad Pro 12.9" (4th gen, iPad8,11) · iPadOS 27.2.1 · Developer Mode on |
| CoreDevice id (devicectl) | `81C39126-2832-5A48-8EF2-CD06897ED591` |
| Xcode destination id | `00008027-000E548934E2402E` (not the iPhone's `00008140-…`) |
| Signing | team NP93NS36XB, automatic, Xcode-managed profile, "Apple Development: Gaurav Narasimhan" |
| Pairing | keys mode, device `ad59ef643093` ("iPad" in `roof-phone devices`) |
| Helper on the Mac | 0.12.0 (v2 and v3 pages need ≥ 0.11.0 / 0.12.0) |

## First time (owner, once)

1. Cable the iPad to the Mac, unlock it, tap **Trust**.
2. iPad: **Settings › Privacy & Security › Developer Mode › On** → restart → **Turn On**. (Check from the Mac:
   `xcrun devicectl device info details --device <coredevice id> | grep developerModeStatus` → `enabled`.)
3. Xcode is signed in with the owner's Apple ID (Settings › Accounts); `bash ios/pad-device.sh` opens the project on
   OneRoofPhone and shows the steps. Command-line builds then sign with that account too (`-allowProvisioningUpdates`).

## TestFlight only (owner 2026-12-08)

The owner's iPad and iPhone get One Roof from **TestFlight only**. Each new version: bump `CURRENT_PROJECT_VERSION`, archive the OneRoofPhone scheme, upload with the App Store Connect API key (`~/.config/oneroof/sign.env`, `xcodebuild -exportArchive -authenticationKey…`), and tell the owner the build number. The cable install below is for a development iPad only; never use it on the owner's devices (same bundle id, it fights the TestFlight copy).

## Install or update (development iPad only) (an agent can do it; cable connected, iPad unlocked)

```bash
cd ~/Projects/labs/oneroof/ios && xcodegen generate
PATH=/usr/bin:/bin:/usr/sbin:/sbin:$PATH xcodebuild -project OneRoofPhone.xcodeproj -scheme OneRoofPhone \
  -destination 'id=00008027-000E548934E2402E' -derivedDataPath build/device-dd -clonedSourcePackagesDirPath build/spm \
  -allowProvisioningUpdates build
xcrun devicectl device install app --device 81C39126-2832-5A48-8EF2-CD06897ED591 "build/device-dd/Build/Products/Debug-iphoneos/One Roof.app"
xcrun devicectl device process launch --device 81C39126-2832-5A48-8EF2-CD06897ED591 io.github.gaurav8936.oneroof.ios
```

Reinstalling keeps the pairing (it is in the app's Keychain). Find ids again with `xcrun devicectl list devices`
and `xcodebuild -scheme OneRoofPhone -showdestinations`. When a version needs newer helper routes, install the helper
too: `bash bridge/install.sh` (restarts it; the iPhone reconnects by itself).

## v7: the old iPad-only app

Up to v6 the iPad had its own app (bundle `io.github.gaurav8936.oneroof.ipad`). Since v7 the iPad runs the one universal
One Roof (`io.github.gaurav8936.oneroof.ios`, the same app as the iPhone's): delete the old icon on the iPad, and pair the
universal app once (below) — a new app has its own keychain, so the old pairing does not carry over. The signed universal
build carries Push, the App Group and the shared keychain; command-line signing (`-allowProvisioningUpdates`) handles them.

## Pair (or re-pair) with its own key

```bash
LINK=$(~/.local/bin/roof-phone pair --no-qr --no-wait | grep -o 'oneroof://[^ ]*' | head -1)
qrencode -s 14 -m 3 -o <scratch>/ipad-pair.png "$LINK" && open -a Preview <scratch>/ipad-pair.png
```

The owner scans it with the iPad's Camera → "Open in One Roof". Check: `roof-phone devices` lists the iPad, and
`bridge.log` shows `POST /api/s` from its address. Then close Preview and delete the PNG. Never use `bridge/pair.sh`
for a new device: it carries the shared token (gotcha 20261208_ipad_paired_with_the_shared_token…).

## Limits of this route

- An Xcode-installed app expires (about a year on a paid team; 7 days on a free one): reinstall as above.
- No push alerts (the target has no Push capability yet): TestFlight + push is LAB-2865.
- Localhost pages open through the preview proxy: home Wi-Fi or Tailscale, not the relay yet (LAB-2863).

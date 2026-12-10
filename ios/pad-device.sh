#!/usr/bin/env bash
# LAB-ONEROOF-IPAD · put One Roof for iPad on your own iPad, straight from Xcode (no TestFlight).
#   bash ~/Projects/labs/oneroof/ios/pad-device.sh
# Makes the Xcode project, opens Xcode on the OneRoofPhone scheme (one universal app since LAB-2877), and prints the four clicks left (Xcode signs with your
# Apple account; the command line here has none). Then shows the pairing code for the iPad to scan.
set -euo pipefail
cd "$(dirname "$0")"
xcodegen generate >/dev/null
open OneRoofPhone.xcodeproj
cat <<'STEPS'

One Roof for iPad on your iPad — once:
  1. Plug the iPad into this Mac with a cable, unlock it, tap "Trust".
  2. On the iPad: Settings › Privacy & Security › Developer Mode › On (it restarts; confirm "Turn On").
     (The switch appears only after step 1 and step 3 have been tried once.)
  3. In Xcode (just opened): at the top, pick the scheme "OneRoofPhone" and your iPad as the device.
     Target OneRoofPhone › Signing & Capabilities: Team = your team (NP93NS36XB), "Automatically manage signing" on.
  4. Press ⌘R. The first time, on the iPad: Settings › General › VPN & Device Management › trust your developer app.

Then pair it with this Mac: scan the code below with the iPad's Camera and tap "Open in One Roof".
It is a one-time code for the iPad's own key (keys mode: works through the relay too, revocable on its own).
(Afterwards the cable is not needed: it reaches the Mac over Wi-Fi, Tailscale or the relay, like the iPhone.)
STEPS
# keys pairing (roof-phone pair), not bridge/pair.sh: that one carries the shared token (no relay, no per-device revoke)
"/Users/gauravnarasimhan/.local/bin/roof-phone" pair

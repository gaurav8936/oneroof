#!/usr/bin/env bash
# LAB-2658 · Owner, once: the iPhone app with alerts sent by your Mac. Command-line Xcode has no Apple account on this
# Mac ("No Accounts"), so the signing that adds the Push capability happens in Xcode's window:
#   bash ~/Projects/labs/oneroof/ios/archive-with-push.sh
#   → Xcode opens → Product › Archive → Organizer → Distribute App → App Store Connect → Upload.
set -euo pipefail
cd "$(dirname "$0")"
# A new build number, or App Store Connect refuses the upload as a duplicate.
sed -i '' "s/CURRENT_PROJECT_VERSION: \"[0-9]*\"/CURRENT_PROJECT_VERSION: \"$(date +%Y%m%d%H%M)\"/" project.yml
xcodegen generate --spec project-push.yml
open OneRoofPhone.xcodeproj
echo "Xcode is open: choose 'Any iOS Device (arm64)', then Product › Archive. Signing adds Push automatically."

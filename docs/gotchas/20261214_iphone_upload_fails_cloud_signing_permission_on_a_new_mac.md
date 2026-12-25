# iPhone upload from a new Mac: "Cloud signing permission error" and "No profiles … were found"

**Found:** 14 Dec 2026, first iPhone dev release from the M5 Mac (ONR-37).

**Symptom.** `xcodebuild archive` works, but `xcodebuild -exportArchive … -authenticationKey…` (destination upload) fails for all three bundle ids (`…oneroof.ios`, `.notify`, `.widgets`) with `Cloud signing permission error: You haven't been given access to cloud-managed distribution certificates` and `No profiles for '…' were found`.

**Cause.** The App Store Connect API key's role can read certificates, bundle ids and builds but may not use cloud-managed signing or create profiles (`POST /v1/profiles` → HTTP 403). The old Mac had App Store profiles from Xcode's own window; a new Mac has none.

**Fix (done once, by the owner, 14 Dec).** Three App Store Connect distribution profiles on developer.apple.com, signed by the local Apple Distribution certificate, named exactly `One Roof App Store app` / `… notify` / `… widgets`. `ios/asc-profiles.py` finds them by name and installs them; `ios/dev-release.sh` exports with manual signing using them. They expire after a year (or when the Distribution certificate is renewed): make them again with the same names.

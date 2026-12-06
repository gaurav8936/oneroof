# App Store asks for 13-inch iPad screenshots on an iPhone-only app

**Found:** 2026-12-05 (iPhone 1.0 build 202612050940)

**Symptom:** "Unable to Add for Review: You must upload a screenshot for 13-inch iPad displays."

**Cause:** `ios/project.yml` set `TARGETED_DEVICE_FAMILY: "1"` at the project level, but xcodegen gives an iOS
application target its own default of `"1,2"`, which wins. The archive's Info.plist had `UIDeviceFamily = [1, 2]`.

**Fix:** set `TARGETED_DEVICE_FAMILY: "1"` on the app target's settings, rebuild, check
`/usr/libexec/PlistBuddy -c "Print :UIDeviceFamily" <archive>/Products/Applications/*.app/Info.plist` shows only `1`,
upload, and attach the new build.

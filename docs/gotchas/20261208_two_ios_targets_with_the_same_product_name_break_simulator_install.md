# Two iOS targets with the same product name break the simulator install ("Mismatched bundle IDs")

**Found:** 2026-12-08 · **Project:** LAB-ONEROOF-IPAD · **Applies to:** `ios/project.yml` (OneRoofPhone, OneRoofPad)

**Symptom:** `xcrun simctl install` of the iPad app fails with `Mismatched bundle IDs … Failed to set app extension placeholders for io.github.gaurav8936.oneroof.ipad`, right after the iPhone target was built into the same derived-data folder.

**Why:** both targets had `PRODUCT_NAME: One Roof`, so both built `Debug-iphonesimulator/One Roof.app`. The iPhone build left its extensions (widgets, notify) in that folder; the iPad build wrote over the rest, and the result mixed two apps.

**Do instead:** give each app target its own `PRODUCT_NAME` (the iPad's is `OneRoofPad`); the home-screen name comes from `CFBundleDisplayName` ("One Roof") in its Info.plist. If it already happened, delete the mixed `.app` and rebuild.

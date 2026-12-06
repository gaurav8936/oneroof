# App Store Connect rejects iPhone screenshots: "File dimensions are invalid"

**Found:** 2026-12-05 (LAB-ONEROOF-IPHONE, iPhone 1.0 submission)

**Symptom:** dragging 1290×2796 (or 1320×2868, 1284×2778) screenshots into the version page gives "File dimensions are
invalid". Dropping them on the "Header and Search Results" tab gives the same error.

**Cause:** in 2026 the one required iPhone slot is "iPhone with Dynamic Island (medium display)", which accepts only
1206×2622 or 1179×2556 (portrait). The Header/Search Results tab is a separate, optional creative asset with other sizes.

**Fix:** use the "App Previews and Screenshots" tab, medium-display slot, at 1206×2622:
`sips -s format png --resampleHeight 2622 in.PNG --out out.png && sips --cropToHeightWidth 2622 1206 out.png`.
Apple scales that set to the other iPhone sizes.

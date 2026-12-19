# The gesture smoke fails on every edge drag when the owner's rail is wide

**Found:** 2026-12-18 (dev release 2.2.6-dev.23) · **Tracked:** ONR-198

**Symptom:** `ui-gestures` 25/37 (or 31/37): every "edge drags" check fails with the width unchanged (G1–G3 palette
232, G6 Tools, G7 Experiments, G8 Inbox, G17 Sessions). The same build passed 37/37 run by hand. Dev releases from dev.17
to dev.23 went out with `--skip-smoke`.

**Cause:** the test profile is a copy of the owner's real preferences (`make-profile.sh`), including
`v2.railWidth.<window>`. The journeys drag at fixed window points measured with the default rail (66). With the owner's
rail dragged to 132 every edge sits 66 points further right, so each drag lands beside the edge and moves nothing.
The release recreates the profile every run, so the result followed whatever the owner's rail was at that moment.

**Fix:** the `railwidth <pt>` self-test step; `ui-gestures.txt` and `chart-zoom.txt` pin `railwidth 66` right after
`frame`. A journey that drags at fixed points must pin every width it depends on (`columnwidth`, `railwidth`).

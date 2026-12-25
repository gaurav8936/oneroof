# The gesture smoke cannot run on a locked screen

**Found:** 2026-12-18 (dev release 2.2.6-dev.23) · **Tracked:** ONR-198

**Symptom:** with the Mac locked during a dev release, `ui-gestures` failed scroll checks (offset got 0) on top of the
edge drags. A release takes about 20 minutes, long enough for an idle Mac to lock before the gesture step.

**Fix:** `oneroof-upgrade.sh` keeps the display awake while it runs (`caffeinate -dimsu -w $$`) and stops with exit 4 and
a plain message when the screen is locked, at the start and again just before the gestures. Unlock and run again; the
build is cached.

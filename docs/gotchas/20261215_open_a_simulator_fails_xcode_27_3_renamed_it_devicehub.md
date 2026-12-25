# `open -a Simulator` fails: Xcode 27.3 renamed the Simulator app to DeviceHub

**Found:** 2026-12-15 (ONR-70/71, visible simulator battery)

**Symptom.** `ios/Tests/sim-battery.py --visible` booted the simulator and ran every check, but no simulator window ever appeared on screen. `open -a Simulator` printed "Unable to find application named 'Simulator'".

**Cause.** Xcode 27.3 ships the simulator front end as **DeviceHub.app**:
`/Applications/Xcode.app/Contents/Applications/DeviceHub.app`. The old `Simulator.app` name is gone, so anything that opens the app by name finds nothing, and the headless `simctl` run carries on unseen.

**Fix.** Open it by path: `open "$(xcode-select -p)/../Applications/DeviceHub.app"`. `sim-battery.py`'s `open_simulator_window` now does this (commit 5d9095a8 and the ones before it).

**Check.** `ls "$(xcode-select -p)/../Applications/"` lists the app name the installed Xcode uses.

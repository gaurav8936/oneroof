# Decision: the iPad app is its own target, sharing the iPhone's code

> **Superseded 2026-12-08 (v7, LAB-2877, owner):** One Roof is one universal app (target OneRoofPhone); the iPad shell is compiled into it and shown on an iPad.

**Status:** DECIDED (agent, recorded for the owner) · **Date:** 2026-12-07 · **Workstream:** LAB-ONEROOF-IPAD · **Linear:** LAB-2853

> **One line:** One Roof for iPad is a new app target, `OneRoofPad`, in the iPhone's Xcode project, compiling the iPhone's connection, terminal, files and look code under its own iPad shell; whether it later merges into one universal App Store app is decided at v6.

## Context

The owner asked for "OneRoof iPad: v1 (new app)", full-featured like the Mac, while the iPhone app stays small. The iPhone app (`ios/OneRoofPhone`, 1.2 in App Review) is iPhone only (`TARGETED_DEVICE_FAMILY: "1"`).

## Options

| Option | For | Against |
|---|---|---|
| (a) Turn on iPad in the iPhone target and branch by size class | one App Store record, one binary | every iPad change risks the iPhone build and its review; the iPad's 16 places would crowd the iPhone code |
| **(b) A new target `OneRoofPad` in `ios/project.yml`** | the iPhone ships untouched; the iPad grows fast; shared code is shared files | two App Store records unless merged later |
| (c) A separate Xcode project | full isolation | duplicates signing, packages and the shared code for nothing |

## Decision

**(b).** Details:

- Bundle `io.github.gaurav8936.oneroof.ipad`, product `OneRoofPad.app`, display name One Roof, iPad only, iOS 17.
- Sources: `ios/OneRoofPad/` plus `ios/OneRoofPhone/` without its entry point (`App.swift`), `ios/Shared/` and `OneRoofNotify/SealedAlert.swift`. The iPhone's `AppModel` moved from `App.swift` to `AppModel.swift` so both apps compile it.
- Shared views say "iPad" or "iPhone" through `thisDevice` (AppModel.swift).
- v1 has no Push capability (alerts need signing; v2), so a simulator build needs no Apple account.
- Shared code moves into a Swift package (`OneRoofKit`) when the iPad starts changing it (v2).
- At v6, before the App Store submission (v7), decide: keep two apps, or merge into one universal app (the iPad shell for `.pad`, the iPhone tabs for `.phone`).

## Consequences

- Every iOS change builds both schemes (`OneRoofPhone`, `OneRoofPad`).
- The iPhone target's behaviour is unchanged (built and its tests pass after the split, 2026-12-07).

# One Roof logo: the Dusk icon set

**Status:** ACCEPTED · **Date:** 2026-12-02 · **Project:** CMN-FOCUS-20261207 · **Owner:** gaurav · **Linear:** LAB-2359

> **One line:** One Roof's logo is the "roof over three floors" mark in the **Dusk** colourway (set 3, muted roof, coloured floors); it replaces the placeholder icon everywhere.

## Decision

The owner chose **Dusk** on 2026-12-02. Until now One Roof used a placeholder icon (`app/Resources/AppIcon.icns`).

**Source folder (the one to use):**

`~/Projects/labs/oneroof/design/handoffs/20261202_new_logo/OneRoof-Icons-3-Muted-roof-coloured-floors/3-Muted-roof-coloured-floors/Dusk/`

The whole handoff (all nine picks, the explorations and zips) is in `design/handoffs/20261202_new_logo/`. Zip backups: `design/handoffs/20261202_new_logo/archive/`.

> ⚠ `design/` is **git-ignored** (design-folder standard). The files exist only on this Mac until they are copied into tracked app resources (LAB-2359). A lift can delete ignored folders: wrap lifts in `scripts/protect-ignored.sh save/restore`.

## The mark

A dark slate roof (a chevron) over three rounded floors: amber, rose, lavender, on a warm off-white tile. The floors read as sessions under one roof.

| Part | Colour |
|---|---|
| Roof | `#3D4660` slate |
| Floor 1 (top) | `#C99A6B` amber |
| Floor 2 | `#B0787A` rose |
| Floor 3 | `#7E7AA6` lavender |
| Tile | `#F4EFE6` off-white, edge `#E2DACB` |
| Roof on dark UI (`Mark-dark.svg`) | `#E8E4DA` light |

## The files in Dusk/ and where each goes

| File | Use |
|---|---|
| `AppIcon.appiconset/` | Xcode `Assets.xcassets` (all macOS sizes + `Contents.json`) |
| `AppIcon.icns` | SwiftPM / non-Xcode build: replaces `app/Resources/AppIcon.icns` (`CFBundleIconFile`) |
| `AppIcon.svg`, `AppIcon-1024.png` | source and master (App Store listing icon, website) |
| `Mark.svg`, `Mark-20/40/60/512.png` | the mark alone: rail, header, About box |
| `Mark-dark.svg` | light-roof mark for dark UI |
| `MenuBarIconTemplate.png` (+ `@2x`), `MenuBarTemplate.svg` | status-item icon; set `isTemplate = true` |

## Where it must appear (LAB-2359)

Mac app icon and Dock · menu bar status item · rail/header/About mark (light and dark) · the iPhone/iPad app (F1, needs an iOS icon set made from `AppIcon.svg`) · the Mac App Store listing (F3) · the One Roof launch page and blog.

## Not chosen

Sets 1 (Quiet blues) and 2 (Quiet naturals), and the other two colourways in set 3 (Agents-muted, Harbour). They stay in the handoff folder for reference.

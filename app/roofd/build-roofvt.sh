#!/usr/bin/env bash
# Build RoofVT (roofd's headless terminal, Zig over Ghostty's ghostty-vt, T14 §3b) and wrap it as
# libtool goes through scripts/toolshim/libtool (Xcode 27 drops misaligned zig archive members; 2026-12-14).
# Vendor/RoofVT.xcframework: one static archive (RoofVT + simdutf, highway, utfcpp) with RoofVT.h and a module map.
# Uses the same pinned Ghostty source and zig as scripts/build-ghosttykit.sh.
#
#   roofd/build-roofvt.sh          build and link into Vendor/
set -euo pipefail
APP="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd -P)"
cd "$APP"
if [ -z "${ONEROOF_GHOSTTY_DIR:-}" ] && [ -L Vendor/GhosttyKit.xcframework ]; then
  ONEROOF_GHOSTTY_DIR="$(cd "$(dirname "$(readlink -f Vendor/GhosttyKit.xcframework)")/.." && pwd)"
fi
DIR="${ONEROOF_GHOSTTY_DIR:-$HOME/Library/Caches/oneroof/ghostty}"
ZIG="${ZIG:-/opt/homebrew/opt/zig@0.15/bin/zig}"
[ -f "$DIR/src/lib_vt.zig" ] || { echo "build-roofvt: no Ghostty source at $DIR (run scripts/build-ghosttykit.sh first)" >&2; exit 1; }
[ -x "$ZIG" ] || { echo "build-roofvt: zig 0.15 not found at $ZIG (brew install zig@0.15)" >&2; exit 1; }

cd roofd/RoofVT
ln -sfn "$DIR" ghostty
# A release build (Ghostty source outside the home folder, from tools/package-app.sh) uses the neutral package cache
# build-ghosttykit.sh --release-build seeded next to it: C/C++ sources from zig's default cache (~/.cache/zig) would
# put that home-folder path in the binary (highway's __FILE__), and the release gate rejects it.
case "$DIR" in
  "$HOME"/*) ;;
  *) export ZIG_GLOBAL_CACHE_DIR="$(dirname "$DIR")/zig-cache"; export ZIG_LOCAL_CACHE_DIR="$PWD/.zig-cache-release"
     mkdir -p "$ZIG_GLOBAL_CACHE_DIR/p" ;;
esac
"$ZIG" build --release=fast
OUT="$APP/build/RoofVT"
# ONR-42 (Xcode 27.2): headers in include/RoofVT/, so SwiftPM's copy does not collide with GhosttyKit's
# include/module.modulemap ("Multiple commands produce …/include/module.modulemap").
rm -rf "$OUT" && mkdir -p "$OUT/include/RoofVT"
"$APP/scripts/toolshim/libtool" -static -o "$OUT/libroofvt.a" zig-out/lib/libroofvt.a zig-out/lib/libsimdutf.a zig-out/lib/libhighway.a zig-out/lib/libutfcpp.a 2>/dev/null
cp include/RoofVT.h "$OUT/include/RoofVT/"
cat > "$OUT/include/RoofVT/module.modulemap" <<'MAP'
module RoofVT {
    header "RoofVT.h"
    link "c++"
    export *
}
MAP
rm -rf "$APP/build/RoofVT.xcframework"
xcodebuild -create-xcframework -library "$OUT/libroofvt.a" -headers "$OUT/include" -output "$APP/build/RoofVT.xcframework" >/dev/null
mkdir -p "$APP/Vendor"
rm -rf "$APP/Vendor/RoofVT.xcframework"
cp -R "$APP/build/RoofVT.xcframework" "$APP/Vendor/RoofVT.xcframework"
echo "built: $APP/Vendor/RoofVT.xcframework"

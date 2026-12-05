#!/usr/bin/env bash
# LAB-2743 · One Roof Helper, the public one-line installer:
#   curl -fsSL https://gaurav8936.github.io/oneroof/helper/install.sh | bash
# Downloads the helper's files (published next to this script) into a temp folder, checks them,
# and runs their own install.sh (launchd user agent on port 3972, roof-phone in ~/.local/bin). Nothing needs sudo.
# Works with or without the One Roof Mac app. Remove with: roof-phone uninstall
set -euo pipefail
# The helper's files are published with the site (site/helper/files/, LAB-2790), so the installer never depends on
# what the repo's main branch holds. ONEROOF_HELPER_BASE overrides it (e.g. a local folder served for testing).
BASE="${ONEROOF_HELPER_BASE:-https://gaurav8936.github.io/oneroof/helper/files}"

say() { printf '\033[1m%s\033[0m\n' "$*"; }
[ "$(uname -s)" = Darwin ] || { echo "One Roof Helper runs on macOS only." >&2; exit 1; }

# /usr/bin/python3 is a stub until the Command Line Tools are installed; the helper needs the real one (3.9+).
if ! /usr/bin/python3 -c 'import sys; sys.exit(0 if sys.version_info >= (3, 9) else 1)' 2>/dev/null; then
  say "The helper needs Apple's Command Line Tools (for Python 3)."
  echo "Run:  xcode-select --install   then run this installer again." >&2
  exit 1
fi

tmp="$(mktemp -d)"; trap 'rm -rf "$tmp"' EXIT
say "Downloading One Roof Helper…"
for f in install.sh roof_bridge.py standalone.py procs.py tmuxsrc.py tabs.py roof-phone; do
  curl -fsSL --retry 2 -o "$tmp/$f" "$BASE/$f" || { echo "Could not download $f from $BASE" >&2; exit 1; }
done
/usr/bin/python3 -m py_compile "$tmp/roof_bridge.py" "$tmp/standalone.py" "$tmp/procs.py" "$tmp/tmuxsrc.py" "$tmp/tabs.py" || { echo "Downloaded files are damaged; try again." >&2; exit 1; }
chmod 755 "$tmp/roof-phone"

bash "$tmp/install.sh"
echo
say "Installed. Next:"
echo "  1. roof-phone pair         shows a QR code; scan it with the iPhone's Camera"
echo "  2. roof-phone run claude   start an agent you can see on the phone (or use the One Roof Mac app)"
echo "  Help: https://gaurav8936.github.io/oneroof/iphone/"

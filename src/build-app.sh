#!/bin/bash
# Build LastOpened and wrap the executable in a menu-bar .app bundle.
# Usage: ./build-app.sh [output.app]
set -euo pipefail

cd "$(dirname "$0")"
OUT="${1:-$HOME/Applications/LastOpened.app}"
case "$OUT" in
  /*) ;;
  *) OUT="$(pwd)/$OUT" ;;
esac

swift build -c release
BIN="$(swift build -c release --show-bin-path)/LastOpened"

rm -rf "$OUT"
mkdir -p "$OUT/Contents/MacOS" "$OUT/Contents/Resources"
cp "$BIN" "$OUT/Contents/MacOS/LastOpened"
cp Info.plist "$OUT/Contents/Info.plist"
cp NOTICE "$OUT/Contents/Resources/NOTICE"
cp -R LastOpened/FeltIcons "$OUT/Contents/Resources/FeltIcons"

# Ad-hoc sign so Launch Services will open it. This is not a Developer ID signature.
codesign --force --deep --sign - "$OUT" >/dev/null

echo "built $OUT"

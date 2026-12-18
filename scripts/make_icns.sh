#!/bin/bash
# Build an app .icns from a 1024x1024 PNG using sips and iconutil.
# Usage: scripts/make_icns.sh [source.png] [output.icns]
set -euo pipefail

SRC="${1:-AppIcon-1024.png}"
OUT="${2:-AppIcon.icns}"
if [ ! -f "$SRC" ]; then
    echo "ERROR: icon source '$SRC' not found" >&2
    exit 1
fi

TMP="$(mktemp -d "${TMPDIR:-/tmp}/toon-icns.XXXXXX")"
trap 'rm -rf "$TMP"' EXIT
ICONSET="$TMP/AppIcon.iconset"
mkdir -p "$ICONSET"

make_icon() {
    local px="$1" name="$2"
    sips -z "$px" "$px" "$SRC" --out "$ICONSET/$name" >/dev/null
}
make_icon 16  icon_16x16.png
make_icon 32  icon_16x16@2x.png
make_icon 32  icon_32x32.png
make_icon 64  icon_32x32@2x.png
make_icon 128 icon_128x128.png
make_icon 256 icon_128x128@2x.png
make_icon 256 icon_256x256.png
make_icon 512 icon_256x256@2x.png
make_icon 512 icon_512x512.png
make_icon 1024 icon_512x512@2x.png

mkdir -p "$(dirname "$OUT")"
iconutil -c icns "$ICONSET" -o "$OUT"
echo "Icon written to $OUT"

#!/bin/bash
# Build a drag-to-install disk image for Toon Studio.
# The image holds a "Toon Studio" folder with the app plus ready
# Projects/, Scenes/, Assets/ and Renders/ subfolders, and an
# Applications shortcut. Drag the folder into Applications to install it.
#
# Usage: scripts/build_dmg.sh
# Output: dist/Toon Studio-<version>.dmg
# Environment: TOON_DMG_OUT (override the output .dmg path)
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(sed -n 's/.*version = "\([^"]*\)".*/\1/p' "$REPO/Sources/ToonCore/Version.swift" | head -1)"
BUILD_NUM="$(sed -n 's/.*build = "\([^"]*\)".*/\1/p' "$REPO/Sources/ToonCore/Version.swift" | head -1)"
[ -n "$VERSION" ] || VERSION="0.0.0"
[ -n "$BUILD_NUM" ] || BUILD_NUM="1"

DIST="$REPO/dist"
DMG_OUT="${TOON_DMG_OUT:-$DIST/Toon Studio-${VERSION}.dmg}"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/toon-dmg.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

STUDIO="$STAGE/Toon Studio"
mkdir -p "$STUDIO/Projects" "$STUDIO/Scenes" "$STUDIO/Assets" "$STUDIO/Renders"

# Build the release app straight into the studio folder.
TOON_APP_DEST="$STUDIO/Toon Studio.app" "$REPO/scripts/install_app.sh"

cat > "$STUDIO/Read Me.txt" <<TXT
Toon Studio ${VERSION} (build ${BUILD_NUM})

Install:
1. Drag the "Toon Studio" folder into Applications.
2. Open Toon Studio.app in Applications > Toon Studio.

Saved work stays in this folder:
  Projects/   saved episode projects (.toonproj)
  Scenes/     saved 2D animations (.toon2d) and 3D scenes (.toonscene)
  Assets/     imported images, clips, audio and models
  Renders/    rendered PNG frames, movies and exports

Use File > Reveal Studio Folder in the app to open this folder.
TXT
cp "$STUDIO/Read Me.txt" "$STAGE/Read Me.txt"
ln -s /Applications "$STAGE/Applications"

mkdir -p "$(dirname "$DMG_OUT")"
rm -f "$DMG_OUT"
hdiutil create \
    -volname "Toon Studio" \
    -srcfolder "$STAGE" \
    -ov -format UDZO \
    "$DMG_OUT" >/dev/null
echo "Built $DMG_OUT (Toon Studio ${VERSION}, build ${BUILD_NUM})"

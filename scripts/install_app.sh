#!/bin/bash
# Build Toon Studio in release mode and install "Toon Studio.app" into
# ~/Applications. No Xcode project is needed.
#
# Usage: scripts/install_app.sh
# Environment: TOON_APP_DEST (default: ~/Applications/Toon Studio.app)
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
APP_DEST="${TOON_APP_DEST:-$HOME/Applications/Toon Studio.app}"
BUILD_DIR="$REPO/.build/app-bundle"
STAGE="$BUILD_DIR/Toon Studio.app"

VERSION="$(sed -n 's/.*version = "\([^"]*\)".*/\1/p' "$REPO/Sources/ToonCore/Version.swift" | head -1)"
BUILD_NUM="$(sed -n 's/.*build = "\([^"]*\)".*/\1/p' "$REPO/Sources/ToonCore/Version.swift" | head -1)"
[ -n "$VERSION" ] || VERSION="0.0.0"
[ -n "$BUILD_NUM" ] || BUILD_NUM="1"

echo "Building Toon Studio $VERSION (release)..."
cd "$REPO"
swift build -c release

echo "Making the app icon..."
"$REPO/scripts/make_icns.sh" "$REPO/scripts/AppIcon-1024.png" "$BUILD_DIR/AppIcon.icns" >/dev/null

echo "Assembling the app bundle..."
rm -rf "$STAGE"
mkdir -p "$STAGE/Contents/MacOS" "$STAGE/Contents/Resources"
cp "$REPO/.build/release/ToonRenderer" "$STAGE/Contents/MacOS/ToonRenderer"
chmod +x "$STAGE/Contents/MacOS/ToonRenderer"

# Put the sample scene, prop library and updater inside the app so it works
# when opened from Finder.
/usr/bin/ditto "$REPO/samples" "$STAGE/Contents/Resources/samples"
/usr/bin/ditto "$REPO/library" "$STAGE/Contents/Resources/library"
# Keep the Sakerton clay sample and rig out of the installed app; the repo
# keeps them for tests and command-line 3D rendering.
rm -f "$STAGE/Contents/Resources/samples/sakerton_state_a_set01.glb"
rm -f "$STAGE/Contents/Resources/library/sakerton_rigged.glb"
cp "$REPO/scripts/app_update.sh" "$STAGE/Contents/Resources/update.sh"
chmod +x "$STAGE/Contents/Resources/update.sh"
# Bundle the MCP stdio helper so the in-app MCP panel can point clients at it.
if [ ! -x "$REPO/.build/release/ToonStudioMCP" ]; then
    swift build -c release --product ToonStudioMCP
fi
cp "$REPO/.build/release/ToonStudioMCP" "$STAGE/Contents/Resources/ToonStudioMCP"
chmod +x "$STAGE/Contents/Resources/ToonStudioMCP"
cp "$BUILD_DIR/AppIcon.icns" "$STAGE/Contents/Resources/AppIcon.icns"
# Remember which git commit this bundle was built from so the updater can
# tell when the installed app is behind the repo.
APP_COMMIT="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || echo unknown)"
echo "$APP_COMMIT" > "$STAGE/Contents/Resources/BuildCommit"

cat > "$STAGE/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>Toon Studio</string>
    <key>CFBundleExecutable</key><string>ToonRenderer</string>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundleIdentifier</key><string>com.dylanwells.toonstudio</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Toon Studio</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUM}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>LSApplicationCategoryType</key><string>public.app-category.graphics-design</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
    <key>NSMicrophoneUsageDescription</key><string>Toon Studio records voiceover dialogue onto the Dialogue audio track when you press Record in the Audio panel.</string>
</dict>
</plist>
PLIST

/usr/bin/plutil -lint "$STAGE/Contents/Info.plist" >/dev/null
# Ad-hoc sign so macOS runs the bundle on Apple Silicon.
/usr/bin/codesign --force --deep --sign - "$STAGE" >/dev/null 2>&1 || true

DEST_DIR="$(dirname "$APP_DEST")"
APP_NAME="$(basename "$APP_DEST")"
mkdir -p "$DEST_DIR"
NEW="$DEST_DIR/.$APP_NAME.new"
OLD="$DEST_DIR/.$APP_NAME.old"
rm -rf "$NEW" "$OLD"
/usr/bin/ditto "$STAGE" "$NEW"
if [ -e "$APP_DEST" ]; then
    mv "$APP_DEST" "$OLD"
fi
if ! mv "$NEW" "$APP_DEST"; then
    [ -e "$OLD" ] && mv "$OLD" "$APP_DEST"
    echo "ERROR: could not install $APP_DEST" >&2
    exit 1
fi
rm -rf "$OLD"
echo "Installed $APP_DEST (Toon Studio $VERSION)"

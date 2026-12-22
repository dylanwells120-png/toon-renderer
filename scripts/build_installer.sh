#!/bin/bash
# Build the Toon Studio installer: a window where you choose where the app
# and your projects go. The disk image holds one "Install Toon Studio" app.
#
# Usage: scripts/build_installer.sh
# Output: dist/Toon Studio-<version>-Installer.dmg
# Environment: TOON_INSTALLER_OUT (override the output .dmg path)
set -euo pipefail

REPO="$(cd "$(dirname "$0")/.." && pwd)"
VERSION="$(sed -n 's/.*version = "\([^"]*\)".*/\1/p' "$REPO/Sources/ToonCore/Version.swift" | head -1)"
BUILD_NUM="$(sed -n 's/.*build = "\([^"]*\)".*/\1/p' "$REPO/Sources/ToonCore/Version.swift" | head -1)"
[ -n "$VERSION" ] || { echo "ERROR: could not read the version" >&2; exit 1; }
[ -n "$BUILD_NUM" ] || { echo "ERROR: could not read the build number" >&2; exit 1; }
OUT="${TOON_INSTALLER_OUT:-$REPO/dist/Toon Studio-${VERSION}-Installer.dmg}"
STAGE="$(mktemp -d "${TMPDIR:-/tmp}/toon-installer.XXXXXX")"
trap 'rm -rf "$STAGE"' EXIT

APP="$STAGE/Install Toon Studio.app"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources/Payload"

# Builds every product, the installer included.
TOON_APP_DEST="$APP/Contents/Resources/Payload/Toon Studio.app" "$REPO/scripts/install_app.sh"
cp "$REPO/.build/release/ToonInstaller" "$APP/Contents/MacOS/ToonInstaller"
cp "$APP/Contents/Resources/Payload/Toon Studio.app/Contents/Resources/AppIcon.icns" \
    "$APP/Contents/Resources/AppIcon.icns"

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleDevelopmentRegion</key><string>en</string>
    <key>CFBundleDisplayName</key><string>Install Toon Studio</string>
    <key>CFBundleExecutable</key><string>ToonInstaller</string>
    <key>CFBundleIconFile</key><string>AppIcon.icns</string>
    <key>CFBundleIdentifier</key><string>com.dylanwells.toonstudio.installer</string>
    <key>CFBundleInfoDictionaryVersion</key><string>6.0</string>
    <key>CFBundleName</key><string>Install Toon Studio</string>
    <key>CFBundlePackageType</key><string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key><string>${BUILD_NUM}</string>
    <key>LSMinimumSystemVersion</key><string>14.0</string>
    <key>NSHighResolutionCapable</key><true/>
    <key>NSPrincipalClass</key><string>NSApplication</string>
</dict>
</plist>
PLIST
/usr/bin/plutil -lint "$APP/Contents/Info.plist" >/dev/null
/usr/bin/codesign --force --sign - "$APP"
/usr/bin/codesign --verify --deep "$APP"

mkdir -p "$(dirname "$OUT")"
rm -f "$OUT"
hdiutil create -volname "Install Toon Studio" -srcfolder "$STAGE" -ov -format UDZO "$OUT" >/dev/null
echo "Built $OUT (Toon Studio ${VERSION}, build ${BUILD_NUM})"

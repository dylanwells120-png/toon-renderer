#!/usr/bin/env bash
# Bump Toon Studio's version. Run this for EVERY update pushed to main so the
# version Dylan sees in the app always changes with an update.
# Usage: scripts/bump_version.sh [patch|minor|major]   (default: patch)
#   patch = fixes/small changes, minor = new features, major = big releases.
# The build number always increments by 1.
set -euo pipefail
cd "$(dirname "$0")/.."
FILE="Sources/ToonCore/Version.swift"
KIND="${1:-patch}"

VERSION="$(sed -n 's/.*version = "\([^"]*\)".*/\1/p' "$FILE" | head -1)"
BUILD="$(sed -n 's/.*build = "\([^"]*\)".*/\1/p' "$FILE" | head -1)"
IFS=. read -r MAJOR MINOR PATCH <<< "$VERSION"
case "$KIND" in
  patch) PATCH=$((PATCH + 1)) ;;
  minor) MINOR=$((MINOR + 1)); PATCH=0 ;;
  major) MAJOR=$((MAJOR + 1)); MINOR=0; PATCH=0 ;;
  *) echo "usage: $0 [patch|minor|major]" >&2; exit 1 ;;
esac
NEW_VERSION="$MAJOR.$MINOR.$PATCH"
NEW_BUILD=$((BUILD + 1))

# Portable in-place edit (BSD sed on macOS, GNU sed on Linux).
sed -i.bak \
  -e "s/version = \"$VERSION\"/version = \"$NEW_VERSION\"/" \
  -e "s/build = \"$BUILD\"/build = \"$NEW_BUILD\"/" \
  "$FILE"
rm -f "$FILE.bak"
echo "Toon Studio $VERSION (build $BUILD) -> $NEW_VERSION (build $NEW_BUILD)"

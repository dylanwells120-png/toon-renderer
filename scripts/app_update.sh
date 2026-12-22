#!/bin/bash
# Toon Studio updater. Normally runs from the app bundle
# (Contents/Resources/update.sh), or from the repo as scripts/app_update.sh.
# Updates come only from published GitHub releases. Nothing is built here.
#
# Modes:
#   (no args)             install the latest release and relaunch
#   --check               print UP_TO_DATE or UPDATE_AVAILABLE <version>;
#                         never downloads, swaps the app or relaunches
#   --install-from <path> install a local Toon Studio.app (or a folder holding it)
#
# Environment:
#   TOON_APP_PATH     installed app (default: first found of
#                     /Applications/Toon Studio/Toon Studio.app,
#                     /Applications/Toon Studio.app, ~/Applications/Toon Studio.app)
#   TOON_RELEASE_JSON read this file instead of asking GitHub (for tests)
#   TOON_NO_RELAUNCH  1 = do not open the app after an update (for tests)
set -u

REPO_SLUG="dylanwells120-png/toon-renderer"
if [ -z "${TOON_APP_PATH:-}" ]; then
    APP=""
    for candidate in "/Applications/Toon Studio/Toon Studio.app" \
        "/Applications/Toon Studio.app" \
        "$HOME/Applications/Toon Studio.app"; do
        if [ -d "$candidate" ]; then
            APP="$candidate"
            break
        fi
    done
    APP="${APP:-$HOME/Applications/Toon Studio.app}"
else
    APP="$TOON_APP_PATH"
fi

# macOS can run a downloaded app from a read-only copy ("translocation").
# The mount table says where the real app is; update that one.
case "$APP" in
    */AppTranslocation/*)
        mount_point="${APP%/d/*}"
        real_app="$(/sbin/mount | awk -v m=" on $mount_point (" \
            '{ i = index($0, m); if (i) { print substr($0, 1, i - 1); exit } }')"
        if [ -z "$real_app" ] || [ ! -d "$real_app" ]; then
            echo "ERROR: macOS is running Toon Studio from a temporary copy. Move Toon Studio to Applications in Finder, open it from there and try again." >&2
            exit 1
        fi
        APP="$real_app"
        ;;
esac
RELAUNCH=1
[ "${TOON_NO_RELAUNCH:-0}" = "1" ] && RELAUNCH=0

MODE="update"
INSTALL_FROM=""
while [ $# -gt 0 ]; do
    case "$1" in
        --check)
            MODE="check"
            ;;
        --install-from)
            shift
            if [ $# -eq 0 ]; then
                echo "ERROR: --install-from needs a path" >&2
                exit 2
            fi
            MODE="install-from"
            INSTALL_FROM="$1"
            ;;
        -h|--help)
            sed -n '2,18p' "$0"
            exit 0
            ;;
        *)
            echo "ERROR: unknown option '$1'" >&2
            exit 2
            ;;
    esac
    shift
done

app_dir="$(dirname "$APP")"
app_name="$(basename "$APP")"

relaunch() {
    if [ "$RELAUNCH" = "1" ]; then
        if /usr/bin/open -n "$APP" >/dev/null 2>&1; then
            echo "RELAUNCHED"
            return 0
        fi
        echo "ERROR: the update is installed but Toon Studio could not relaunch. Open $APP by hand." >&2
        return 1
    fi
    return 0
}

install_bundle() {
    local src="$1"
    # Accept a .app bundle, or a folder that holds one.
    if [ ! -f "$src/Contents/MacOS/ToonRenderer" ] && [ -d "$src" ]; then
        if [ -f "$src/Toon Studio.app/Contents/MacOS/ToonRenderer" ]; then
            src="$src/Toon Studio.app"
        else
            local found
            found="$(find "$src" -maxdepth 1 -name '*.app' -type d 2>/dev/null | head -1)"
            if [ -n "$found" ]; then
                src="$found"
            fi
        fi
    fi
    if [ ! -f "$src/Contents/MacOS/ToonRenderer" ] || [ ! -f "$src/Contents/Info.plist" ]; then
        echo "ERROR: '$src' is not a Toon Studio app bundle" >&2
        return 1
    fi
    mkdir -p "$app_dir" || return 1
    local staging="$app_dir/.$app_name.new"
    local backup="$app_dir/.$app_name.old"
    rm -rf "$staging" "$backup"
    if ! /usr/bin/ditto "$src" "$staging"; then
        echo "ERROR: could not copy the new app" >&2
        rm -rf "$staging"
        return 1
    fi
    chmod +x "$staging/Contents/MacOS/ToonRenderer" 2>/dev/null || true
    /usr/bin/codesign --force --deep --sign - "$staging" >/dev/null 2>&1 || true
    if [ -e "$APP" ]; then
        if ! mv "$APP" "$backup"; then
            echo "ERROR: could not move the old app aside" >&2
            rm -rf "$staging"
            return 1
        fi
    fi
    if ! mv "$staging" "$APP"; then
        echo "ERROR: could not put the new app in place" >&2
        rm -rf "$staging"
        if [ -e "$backup" ]; then mv "$backup" "$APP"; fi
        return 1
    fi
    rm -rf "$backup"
    return 0
}

if [ "$MODE" = "install-from" ]; then
    if ! install_bundle "$INSTALL_FROM"; then
        exit 1
    fi
    echo "INSTALLED_FROM $INSTALL_FROM"
    relaunch || exit 1
    exit 0
fi

WORK="$(mktemp -d "${TMPDIR:-/tmp}/toon-update.XXXXXX")" || exit 1
MOUNT=""
cleanup() {
    if [ -n "$MOUNT" ]; then
        /usr/bin/hdiutil detach "$MOUNT" -force >/dev/null 2>&1
        rmdir "$MOUNT" 2>/dev/null
    fi
    rm -rf "$WORK"
}
trap cleanup EXIT

app_version() {
    /usr/bin/plutil -extract CFBundleShortVersionString raw -o - \
        "$1/Contents/Info.plist" 2>/dev/null
}

# Succeeds when version $1 is newer than version $2 (0.10.0 > 0.9.1).
is_newer() {
    local IFS=. i x y
    local a=($1) b=($2)
    for i in 0 1 2; do
        x="${a[$i]:-0}"; y="${b[$i]:-0}"
        [ "$x" -gt "$y" ] && return 0
        [ "$x" -lt "$y" ] && return 1
    done
    return 1
}

# The latest published release. GitHub leaves out drafts and pre-releases.
RELEASE="$WORK/release.json"
if [ -n "${TOON_RELEASE_JSON:-}" ]; then
    cp "$TOON_RELEASE_JSON" "$RELEASE" || exit 1
elif ! /usr/bin/curl -fsSL --proto '=https' --max-time 30 -H "Accept: application/vnd.github+json" \
    "https://api.github.com/repos/$REPO_SLUG/releases/latest" -o "$RELEASE" 2>/dev/null; then
    echo "ERROR: could not check GitHub for a new release. Check your network and try again." >&2
    exit 1
fi
release_field() { /usr/bin/plutil -extract "$1" raw -o - "$RELEASE" 2>/dev/null; }

tag="$(release_field tag_name)"
latest="${tag#v}"
if ! [[ "$latest" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]]; then
    echo "ERROR: could not read the latest release version from GitHub." >&2
    exit 1
fi
installed="$(app_version "$APP")"
[[ "$installed" =~ ^[0-9]+\.[0-9]+\.[0-9]+$ ]] || installed="0.0.0"

if ! is_newer "$latest" "$installed"; then
    if [ "$MODE" = "check" ]; then echo "UP_TO_DATE"; else echo "ALREADY_UP_TO_DATE"; fi
    exit 0
fi
if [ "$MODE" = "check" ]; then
    echo "UPDATE_AVAILABLE $latest"
    exit 0
fi

mkdir -p "$app_dir" 2>/dev/null
if [ ! -w "$app_dir" ]; then
    echo "ERROR: Toon Studio can't write to $app_dir. Download the installer from https://github.com/$REPO_SLUG/releases/latest instead." >&2
    exit 1
fi

url=""
digest=""
count="$(release_field assets)"
[[ "$count" =~ ^[0-9]+$ ]] || count=0
for ((i = 0; i < count; i++)); do
    case "$(release_field "assets.$i.name")" in
        *-Installer.dmg)
            url="$(release_field "assets.$i.browser_download_url")"
            digest="$(release_field "assets.$i.digest")"
            break
            ;;
    esac
done
case "$url" in
    "https://github.com/$REPO_SLUG/releases/download/"*) ;;
    *)
        echo "ERROR: release $latest has no installer to download yet. Try again later." >&2
        exit 1
        ;;
esac
if ! [[ "$digest" =~ ^sha256:[0-9a-f]{64}$ ]]; then
    echo "ERROR: release $latest has no checksum, so the download can't be verified." >&2
    exit 1
fi

echo "Downloading Toon Studio $latest..."
if ! /usr/bin/curl -fsSL --proto '=https' --connect-timeout 30 --speed-limit 1000 --speed-time 60 \
    --retry 2 "$url" -o "$WORK/update.dmg" 2>/dev/null; then
    echo "ERROR: the download failed. Check your network and free disk space, then try again." >&2
    exit 1
fi
actual="$(/usr/bin/shasum -a 256 "$WORK/update.dmg" | awk '{print $1}')"
if [ "sha256:$actual" != "$digest" ]; then
    echo "ERROR: the download doesn't match the release, so it was not installed. Try again." >&2
    exit 1
fi

# macOS refuses to mount an image on an external drive, where TMPDIR may be.
MOUNT="$(mktemp -d /tmp/toon-update-mount.XXXXXX)" || exit 1
if ! /usr/bin/hdiutil attach -nobrowse -readonly -mountpoint "$MOUNT" \
    "$WORK/update.dmg" >/dev/null 2>&1; then
    echo "ERROR: could not open the downloaded update." >&2
    exit 1
fi
payload="$MOUNT/Install Toon Studio.app/Contents/Resources/Payload/Toon Studio.app"
if [ "$(app_version "$payload")" != "$latest" ] \
    || ! /usr/bin/codesign --verify --deep "$payload" >/dev/null 2>&1; then
    echo "ERROR: the downloaded update is damaged or isn't version $latest, so it was not installed." >&2
    exit 1
fi

echo "Installing Toon Studio $latest..."
if ! install_bundle "$payload"; then
    exit 1
fi
echo "UPDATED"
relaunch || exit 1
exit 0

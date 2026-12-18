#!/bin/bash
# Toon Studio updater. Normally runs from the app bundle
# (Contents/Resources/update.sh), or from the repo as scripts/app_update.sh.
#
# Modes:
#   (no args)             pull main, build release, replace the app, relaunch
#   --check               print UP_TO_DATE or UPDATE_AVAILABLE <sha>
#   --install-from <path> install a local Toon Studio.app (or a folder holding it)
#
# Environment:
#   TOON_REPO_PATH    local repo (default: ~/Developer/toon-renderer)
#   TOON_APP_PATH     installed app (default: first found of
#                     /Applications/Toon Studio/Toon Studio.app,
#                     /Applications/Toon Studio.app, ~/Applications/Toon Studio.app)
#   TOON_REMOTE_URL   repo URL used when cloning
#   TOON_NO_RELAUNCH  1 = do not open the app after an update (for tests)
set -u

REPO="${TOON_REPO_PATH:-$HOME/Developer/toon-renderer}"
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
REMOTE_URL="${TOON_REMOTE_URL:-https://github.com/dylanwells120-png/toon-renderer.git}"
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
            sed -n '2,15p' "$0"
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

ensure_repo() {
    if [ ! -d "$REPO/.git" ]; then
        echo "Cloning Toon Studio into $REPO ..."
        mkdir -p "$(dirname "$REPO")" || return 1
        if [ -e "$REPO" ] && [ "$(ls -A "$REPO" 2>/dev/null)" ]; then
            echo "ERROR: $REPO exists but is not a git repository" >&2
            return 1
        fi
        if ! git clone --branch main "$REMOTE_URL" "$REPO" 2>&1; then
            echo "ERROR: git clone failed. Check your network and GitHub login." >&2
            return 1
        fi
    fi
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

if ! ensure_repo; then
    exit 1
fi
if ! git -C "$REPO" fetch origin main --quiet 2>&1; then
    echo "ERROR: could not fetch updates from GitHub. Check your network and git login." >&2
    exit 1
fi
local_sha="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || true)"
remote_sha="$(git -C "$REPO" rev-parse origin/main 2>/dev/null || true)"
if [ -z "$local_sha" ] || [ -z "$remote_sha" ]; then
    echo "ERROR: could not read git commits in $REPO" >&2
    exit 1
fi
# Commit recorded inside the installed app bundle by install_app.sh.
app_commit="$(cat "$APP/Contents/Resources/BuildCommit" 2>/dev/null || true)"

# The installed app matches the repo when it was built from the current
# local HEAD and local HEAD already contains origin/main (nothing to pull).
# This also stops rebuild/relaunch loops on unpushed local commits.
is_up_to_date() {
    [ "$app_commit" = "$local_sha" ] \
        && git -C "$REPO" merge-base --is-ancestor "$remote_sha" "$local_sha" >/dev/null 2>&1
}

if [ "$MODE" = "check" ]; then
    if is_up_to_date; then
        echo "UP_TO_DATE"
    else
        echo "UPDATE_AVAILABLE $(git -C "$REPO" rev-parse --short origin/main)"
    fi
    exit 0
fi

if [ "$local_sha" != "$remote_sha" ]; then
    echo "Pulling latest main..."
    if ! git -C "$REPO" checkout main >/dev/null 2>&1; then
        echo "ERROR: could not switch the repo to main" >&2
        exit 1
    fi
    if ! git -C "$REPO" pull --ff-only origin main 2>&1; then
        echo "ERROR: could not pull main. Commit or stash local changes in $REPO and try again." >&2
        exit 1
    fi
fi

# Rebuild when git moved, or when the installed app was built from an older
# commit (for example after committing and pushing from this same repo).
local_sha="$(git -C "$REPO" rev-parse HEAD 2>/dev/null || true)"
if is_up_to_date; then
    echo "ALREADY_UP_TO_DATE"
    exit 0
fi

echo "Building Toon Studio..."
if ! TOON_APP_DEST="$APP" "$REPO/scripts/install_app.sh" 2>&1; then
    echo "ERROR: build or install failed" >&2
    exit 1
fi
echo "UPDATED"
relaunch || exit 1
exit 0

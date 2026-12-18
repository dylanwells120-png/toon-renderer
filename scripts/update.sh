#!/bin/bash
# One-line terminal update for Toon Studio: pull main, build release, replace
# the installed app (found under /Applications or ~/Applications) and reopen it.
#
# Usage: scripts/update.sh
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
export TOON_REPO_PATH="$REPO"
exec "$REPO/scripts/app_update.sh" "$@"

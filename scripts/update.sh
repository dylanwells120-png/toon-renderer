#!/bin/bash
# One-line terminal update for Toon Studio: install the latest GitHub release
# over the installed app (found under /Applications or ~/Applications) and
# reopen it. To build from source instead, use scripts/install_app.sh.
#
# Usage: scripts/update.sh [--check]
set -euo pipefail
REPO="$(cd "$(dirname "$0")/.." && pwd)"
exec "$REPO/scripts/app_update.sh" "$@"

#!/usr/bin/env bash
# Regenerates the README images in docs/images. Pass demo apps (or files) as arguments.
# Usage: scripts/screenshots.sh Demo1.app Demo2.app notes.txt
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
[[ $# -gt 0 ]] || { echo "usage: $0 demo-apps..." >&2; exit 1; }
files="$(IFS=:; echo "$*")"
pkill -x nagmenot 2>/dev/null || true
NAGMENOT_SCREENSHOTS="$ROOT/docs/images" NAGMENOT_DEMO_FILES="$files" \
  "$ROOT/build/NagMeNot.app/Contents/MacOS/nagmenot"

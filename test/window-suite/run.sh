#!/bin/bash
# The pill and the setup window: test/window-suite/run.sh [tree]
#   closing setup keeps a live take's pill and nothing else, and the red button
#   never frees the window setup reopens. AppKit's show, focus and hide calls are
#   replaced first, so nothing appears and focus never moves.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
SRC="$TREE/app/Sources"
WORK="$(mktemp -d /tmp/wc-window-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -o "$WORK/suite" "$HERE/main.swift" \
  "$SRC"/{PillController,PillView,PillMic,MicSegment,MicPriority,SetupController,SetupView,Theme,KbdChip}.swift \
  2>"$WORK/build.log" || { grep 'error:' "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
"$WORK/suite"

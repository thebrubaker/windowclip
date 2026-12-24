#!/bin/bash
# The pill, the setup window and the picker: test/window-suite/run.sh [tree]
#   closing setup keeps a live take's pill and nothing else, the red button never
#   frees the window setup reopens, and a picture in the picker is one that opening
#   took. AppKit's show, focus and hide calls and every ScreenCaptureKit call are
#   replaced first, so nothing appears, focus never moves and no screen is read.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
SRC="$TREE/app/Sources"
WORK="$(mktemp -d /tmp/wc-window-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -o "$WORK/suite" "$HERE"/{main,picker}.swift \
  "$SRC"/{PillController,PillView,PillMic,MicSegment,MicPriority,SetupController,SetupView,Theme,KbdChip}.swift \
  "$SRC"/{PickerController,PickerView,Thumbnails,CaptureTarget}.swift \
  2>"$WORK/build.log" || { grep 'error:' "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
"$WORK/suite"

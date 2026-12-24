#!/bin/bash
# The pill, the setup window and choosing by pointing: test/window-suite/run.sh [tree]
#   closing setup keeps a live take's pill and nothing else, the red button never
#   frees the window setup reopens, and pointing lights, picks, photographs and ends
#   as it should. AppKit's show, focus and hide calls and every ScreenCaptureKit call
#   are replaced first, so nothing appears, focus never moves and no screen is read.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
SRC="$TREE/app/Sources"
WORK="$(mktemp -d /tmp/wc-window-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ -f "$SRC/Pointing.swift" ]]; then
  PICKER=("$HERE"/{picker,desk}.swift "$SRC"/{PickerController,PickerHighlight,PickerBarView,Pointing,WindowPicture,CaptureTarget}.swift)
  if [[ -f "$SRC/WindowRaiser.swift" ]]; then PICKER+=("$HERE/front.swift" "$SRC/WindowRaiser.swift"); else PICKER+=("$HERE/front-none.swift"); fi
else
  PICKER=("$HERE/picker-none.swift" "$SRC"/{PickerController,PickerView,Thumbnails,CaptureTarget}.swift)
fi
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -o "$WORK/suite" "$HERE/main.swift" "${PICKER[@]}" \
  "$SRC"/{PillController,PillView,PillMic,MicSegment,MicPriority,SetupController,SetupView,Theme,KbdChip}.swift \
  2>"$WORK/build.log" || { grep -A3 -E 'error:|Undefined symbols|duplicate symbol' "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
"$WORK/suite"

#!/bin/bash
# The pill, the app's two windows, its menu bar icon and choosing by pointing:
#   test/window-suite/run.sh [tree]
#   closing a window keeps a live take's pill and nothing else, the red button never
#   frees the window setup reopens, and pointing lights, picks, photographs and ends
#   as it should, with whatever its bar holds. A press on the icon opens choosing or the
#   short menu, and the settings window follows the backgrounds. AppKit's show, focus and hide calls and
#   every ScreenCaptureKit call are replaced first, so nothing appears, focus never
#   moves and no screen is read.
set -uo pipefail
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
SRC="$TREE/app/Sources"
WORK="$(mktemp -d /tmp/wc-window-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ -f "$SRC/Pointing.swift" ]]; then
  PICKER=("$HERE"/{picker,desk}.swift "$SRC"/{PickerController,PickerHighlight,PickerBarView,Pointing,WindowPicture,CaptureTarget}.swift)
  if [[ -f "$SRC/WindowRaiser.swift" ]]; then PICKER+=("$HERE/front.swift" "$SRC/WindowRaiser.swift"); else PICKER+=("$HERE/front-none.swift"); fi
  if [[ -f "$SRC/PickerExit.swift" ]]; then PICKER+=("$HERE/sheet.swift" "$SRC/PickerExit.swift"); else PICKER+=("$HERE/sheet-none.swift"); fi
  if [[ -f "$SRC/BarShelf.swift" ]]; then
    PICKER+=("$HERE"/{bar,bar-stubs,movie}.swift "$SRC"/{BarShelf,PickerLarger,Backgrounds,RecentRecordings}.swift "$TREE/cmd/recorder/Sizing.swift")
    if [[ -f "$SRC/RecordingDrag.swift" ]]; then PICKER+=("$HERE/drag.swift" "$SRC/RecordingDrag.swift"); else PICKER+=("$HERE/drag-none.swift"); fi
    if grep -q onLetGo "$SRC/PillController.swift"; then PICKER+=("$HERE/carry.swift"); else PICKER+=("$HERE/carry-none.swift"); fi
    RECORDER_PADDING="$(sed -n 's/.*let padRatio: CGFloat = \([0-9.]*\).*/\1/p' "$TREE/cmd/recorder/Composer.swift")"
    export RECORDER_PADDING
  else
    PICKER+=("$HERE"/{bar-none,carry-none}.swift)
  fi
else
  PICKER=("$HERE"/{picker-none,carry-none}.swift "$SRC"/{PickerController,PickerView,Thumbnails,CaptureTarget}.swift)
fi
if [[ -f "$SRC/StatusIcon.swift" ]]; then
  "$TREE/app/identity.sh" swift > "$WORK/IdentityTable.swift"
  PICKER+=("$HERE"/{icon,settings}.swift "$SRC"/{StatusIcon,SettingsController,BackgroundsPane,StatusPane,VoiceCopy,Identity}.swift "$WORK/IdentityTable.swift")
else
  PICKER+=("$HERE/icon-none.swift")
fi
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -o "$WORK/suite" "$HERE/main.swift" "${PICKER[@]}" \
  "$SRC"/{PillController,PillView,PillMic,MicSegment,MicPriority,SetupController,SetupView,Theme,KbdChip}.swift \
  2>"$WORK/build.log" || { grep -A3 -E 'error:|Undefined symbols|duplicate symbol' "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
"$WORK/suite"

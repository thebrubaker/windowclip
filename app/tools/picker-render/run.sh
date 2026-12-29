#!/usr/bin/env bash
# Draw what choosing a window looks like to PNGs (2x, offscreen, no panel, no screen capture),
# on a made-up desktop. Usage: run.sh <out-dir> [<folder>]. The folder gives the bar real
# backgrounds: Backgrounds/, background.json and default.jpg, laid out as the app's own.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/../../Sources"
OUT="${1:?usage: run.sh <out-dir> [<folder>]}"
BIN="$(mktemp -d)"
trap 'rm -rf "$BIN"' EXIT
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
  "$HERE"/{main,bar,film,carry}.swift "$SRC"/{PillController,PillView,PillMic,MicSegment,MicPriority,KbdChip,PickerExit}.swift \
  "$SRC"/{Pointing,PickerHighlight,PickerBarView,PickerLarger,RecordingDrag,Backgrounds,CaptureTarget,WindowEnumerator,Theme}.swift \
  -o "$BIN/picker-render"
"$BIN/picker-render" "$OUT" ${2:+"$2"}

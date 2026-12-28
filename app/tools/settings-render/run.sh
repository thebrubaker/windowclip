#!/usr/bin/env bash
# Draw the settings window's panes to PNGs (2x, offscreen; the window is never shown).
# Usage: run.sh <out-dir> [<folder>]. The folder gives it real backgrounds: Backgrounds/,
# background.json and default.jpg, laid out as the app's own. It is only read.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/../../Sources"
OUT="${1:?usage: run.sh <out-dir> [<folder>]}"
BIN="$(mktemp -d)"
trap 'rm -rf "$BIN"' EXIT
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
"$HERE/../../identity.sh" swift > "$BIN/IdentityTable.swift"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" \
  "$HERE/main.swift" "$BIN/IdentityTable.swift" \
  "$SRC"/{SettingsController,BackgroundsPane,StatusPane,Backgrounds,SetupView,PillController,PillView,PillMic,MicSegment,MicPriority,KbdChip,Identity,Theme}.swift \
  "$SRC"/{Pointing,PickerBarView,PickerLarger,PickerHighlight,RecordingDrag,CaptureTarget,WindowEnumerator}.swift \
  -o "$BIN/settings-render"
"$BIN/settings-render" "$OUT" ${2:+"$2"}

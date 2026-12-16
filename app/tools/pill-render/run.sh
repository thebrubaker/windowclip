#!/usr/bin/env bash
# Render the pill's states to PNGs (2x, offscreen, no window). Usage: run.sh <out-dir> [states <code>]
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
SRC="$HERE/../../Sources"
OUT="${1:?usage: run.sh <out-dir>}"
BIN="$(mktemp -d)"
trap 'rm -rf "$BIN"' EXIT
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swiftc -target arm64-apple-macosx15.0 \
  "$HERE/main.swift" "$SRC/PillView.swift" "$SRC/PillMic.swift" "$SRC/MicSegment.swift" "$SRC/MicPriority.swift" "$SRC/Theme.swift" "$SRC/KbdChip.swift" \
  -o "$BIN/pill-render"
shift; "$BIN/pill-render" "$OUT" "$@"

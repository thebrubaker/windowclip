#!/bin/bash
# The mic list: test/mic-suite/run.sh [tree]
#   mics.json's parse and choice (MicPriority.swift), the app's file read
#   (MicInputs.swift, on a scratch path), and the recorder's pick of the device
#   it opens (cmd/recorder/MicPick.swift), all with stand-in devices. Nothing
#   opens a mic: the one real CoreAudio call lists inputs and starts no IO.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d /tmp/wc-mic-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$TREE/app/Sources/MicPriority.swift" ]]; then
  echo "== tree: $TREE has no MicPriority.swift; nothing to test"; exit 2
fi
export DEVELOPER_DIR="${DEVELOPER_DIR:-/Applications/Xcode.app/Contents/Developer}"
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" "$HERE/main.swift" \
  "$TREE/app/Sources/MicPriority.swift" "$TREE/app/Sources/MicInputs.swift" "$TREE/cmd/recorder/MicPick.swift" \
  -o "$WORK/suite" 2>"$WORK/build.log" || { cat "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
"$WORK/suite" "$WORK"

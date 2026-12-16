#!/bin/bash
# Remote voice's receiving side on this Mac: test/voice-suite/receiver.sh [tree]
#   the tree's VoiceReceiver on 127.0.0.1 with a real VoiceSender linked over
#   TCP, a stand-in recorder on the take's unix socket, and the optional extra
#   check the app doesn't set. Loopback only: nothing listens on a network interface.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d /tmp/wc-voice-recv.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$TREE/app/Sources/VoiceReceiver.swift" ]]; then
  echo "== tree: $TREE has no VoiceReceiver.swift; nothing to test"; exit 2
fi
swiftc -O -target "$(uname -m)-apple-macosx15.0" "$HERE/receiver/main.swift" "$TREE"/app/Sources/Voice*.swift \
  -o "$WORK/receiver" 2>"$WORK/build.log" || { cat "$WORK/build.log"; exit 2; }
mkdir "$WORK/sockets"
echo "== tree: $TREE"
"$WORK/receiver" "$WORK/sockets"

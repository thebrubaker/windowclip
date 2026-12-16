#!/bin/bash
# Remote voice's sending side on this Mac: test/voice-suite/sender.sh [tree]
#   the tree's VoiceSender against a scripted relay on a socketpair, its VoiceLink
#   against a real VoiceReceiver on 127.0.0.1, and MicVoiceCapture's guards and
#   buffer conversion. A spy stands in for the mic: no mic, no network interface,
#   no window, no prompt. MicVoiceCapture is only ever started where it must refuse.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d /tmp/wc-voice-send.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$TREE/app/Sources/VoiceLink.swift" ]]; then
  echo "== tree: $TREE has no VoiceLink.swift; nothing to test"; exit 2
fi
swiftc -O -target "$(uname -m)-apple-macosx15.0" "$HERE/sender/main.swift" "$TREE"/app/Sources/Voice*.swift \
  "$TREE/app/Sources/SendVoiceMic.swift" -o "$WORK/sender" 2>"$WORK/build.log" || { cat "$WORK/build.log"; exit 2; }
mkdir "$WORK/sockets"
echo "== tree: $TREE"
"$WORK/sender" "$WORK/sockets"

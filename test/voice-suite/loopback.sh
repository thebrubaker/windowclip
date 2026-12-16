#!/bin/bash
# Remote voice end to end on this Mac: test/voice-suite/loopback.sh [tree]
#   a fake m3 on an offset, drifting clock → a delayed link → the tree's relay
#   (app/Sources/Voice*.swift) → the tree's real recorder on synthetic frames.
#   Socketpairs and a unix socket in scratch; no network, no mic, no screen.
#   About 50 s: 25 s warming the link, then four 3 s takes.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d /tmp/wc-voice-loop.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$TREE/app/Sources/VoiceRelay.swift" || ! -f "$TREE/cmd/recorder/Stream.swift" ]]; then
  echo "== tree: $TREE has no relay or no stream source; nothing to test"; exit 2
fi
ARCH="$(uname -m)"
swiftc -O -target "$ARCH-apple-macosx15.0" "$TREE"/cmd/recorder/*.swift -o "$WORK/recorder" 2>"$WORK/build-recorder.log" \
  || { cat "$WORK/build-recorder.log"; exit 2; }
swiftc -O -target "$ARCH-apple-macosx15.0" "$HERE/loopback/main.swift" "$HERE/../recorder-suite/audio-read.swift" "$TREE"/app/Sources/Voice*.swift \
  -o "$WORK/loopback" 2>"$WORK/build-rig.log" || { cat "$WORK/build-rig.log"; exit 2; }
mkdir "$WORK/takes"
echo "== tree: $TREE (recorder built for $ARCH)"
"$WORK/loopback" "$WORK/recorder" "$WORK/takes"

#!/bin/bash
# Remote voice, no sockets: test/voice-suite/run.sh [tree]
#   the m3 <-> mini wire parser, the clock estimator and the relay's rules,
#   from the tree's app/Sources/Voice*.swift. No recorder, no app, no network.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d /tmp/wc-voice-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$TREE/app/Sources/VoiceWire.swift" ]]; then
  echo "== tree: $TREE has no VoiceWire.swift; nothing to test"; exit 2
fi
swiftc -O -target "$(uname -m)-apple-macosx15.0" "$HERE/main.swift" "$TREE"/app/Sources/Voice*.swift -o "$WORK/suite" 2>"$WORK/build.log" \
  || { cat "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
"$WORK/suite"

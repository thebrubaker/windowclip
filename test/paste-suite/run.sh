#!/bin/bash
# Auto-paste: test/paste-suite/run.sh [tree]
#   which key types ⌘V in a few installed layouts (read from the layout data,
#   none of them switched on), the held-modifier check, and the paste rule.
#   Posts no keystroke and asks macOS for nothing.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
SRC="$TREE/app/Sources"
WORK="$(mktemp -d /tmp/wc-paste-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$SRC/AutoPaste.swift" ]]; then
  echo "== tree: $TREE has no AutoPaste.swift; nothing to test"; exit 2
fi
"$TREE/app/identity.sh" swift > "$WORK/IdentityTable.swift" || exit 2
FLAGS=()
[[ -f "$SRC/HotkeyStepAside.swift" ]] && FLAGS=(-D STEP_ASIDE)
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" ${FLAGS[@]+"${FLAGS[@]}"} -o "$WORK/suite" "$HERE/main.swift" "$SRC/AutoPaste.swift" \
  "$SRC/Identity.swift" "$WORK/IdentityTable.swift" 2>"$WORK/build.log" || { grep 'error:' "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
"$WORK/suite"

#!/bin/bash
# Quick-take retention: test/retention-suite/run.sh [tree]
#   the ledger, the checks that keep a video, the deletes, quick takes leaving an old
#   Recent Recordings list, and that list following files that are renamed, moved or
#   deleted, on files the suite makes in a scratch folder. It names that folder to every
#   pass, so nothing in the user's quick-take folder is read or touched.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
SRC="$TREE/app/Sources"
WORK="$(mktemp -d /tmp/wc-retention-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$SRC/QuickRetention.swift" ]]; then
  echo "== tree: $TREE has no QuickRetention.swift; nothing to test"; exit 2
fi
"$TREE/app/identity.sh" swift > "$WORK/IdentityTable.swift" || exit 2
FOLLOW="$HERE/follow.swift"
grep -q 'func follow(' "$SRC/RecentRecordings.swift" || FOLLOW="$HERE/follow-none.swift"
clang -o "$WORK/holder" "$HERE/holder.c" 2>"$WORK/build-holder.log" || { cat "$WORK/build-holder.log"; exit 2; }
swiftc -swift-version 5 -target "$(uname -m)-apple-macosx15.0" -o "$WORK/suite" "$HERE"/{main,recents}.swift "$FOLLOW" \
  "$SRC/QuickRetention.swift" "$SRC/RecentRecordings.swift" "$SRC/QuickRecord.swift" "$SRC/QuickShortcut.swift" "$SRC/AutoPaste.swift" \
  "$SRC/AppSupport.swift" "$SRC/Log.swift" "$SRC/Identity.swift" "$WORK/IdentityTable.swift" \
  2>"$WORK/build.log" || { grep 'error:' "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
mkdir "$WORK/scratch"
"$WORK/suite" "$WORK/scratch" "$WORK/holder"

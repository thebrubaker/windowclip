#!/bin/bash
# The quick-take shortcut: test/shortcut-suite/run.sh [tree]
#   QuickShortcut.swift and src/shortcut.ts read one table (cases.json) the same
#   way; key codes, the system-shortcut clash and the launch report. Then Caps Lock
#   pressed twice: the rule, the listener and the screens it looks at, all made up. No app,
#   no keyboard.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d /tmp/wc-shortcut-suite.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
if [[ ! -f "$TREE/app/Sources/QuickShortcut.swift" ]]; then
  echo "== tree: $TREE has no QuickShortcut.swift; nothing to test"; exit 2
fi
STEP_ASIDE=("$HERE/step-aside-none.swift")
[[ -f "$TREE/app/Sources/HotkeyStepAside.swift" ]] && STEP_ASIDE=("$HERE/step-aside.swift" "$TREE/app/Sources/HotkeyStepAside.swift")
CAPS_LOCK=("$HERE/caps-lock-none.swift")
[[ -f "$TREE/app/Sources/CapsLockTwice.swift" ]] && CAPS_LOCK=("$HERE/caps-lock.swift" "$TREE/app/Sources/CapsLockTwice.swift" "$TREE/app/Sources/CapsLockKey.swift" "$HERE/caps-wake-none.swift")
[[ -f "$TREE/app/Sources/ScreenOn.swift" ]] && CAPS_LOCK=("${CAPS_LOCK[@]/-wake-none.swift/-wake.swift}" "$TREE/app/Sources/ScreenOn.swift")
swiftc -target "$(uname -m)-apple-macosx15.0" "$HERE/main.swift" "$TREE/app/Sources/QuickShortcut.swift" "${STEP_ASIDE[@]}" "${CAPS_LOCK[@]}" -o "$WORK/suite" 2>"$WORK/build.log" \
  || { cat "$WORK/build.log"; exit 2; }
echo "== tree: $TREE"
status=0
"$WORK/suite" "$HERE/cases.json" "$HERE/lists.json" || status=1
mkdir -p "$WORK/t/src" "$WORK/t/test/shortcut-suite"
cp "$TREE/src/shortcut.ts" "$WORK/t/src/" && cp "$HERE/twin.ts" "$WORK/t/test/shortcut-suite/"
bun "$WORK/t/test/shortcut-suite/twin.ts" "$HERE/cases.json" "$HERE/lists.json" || status=1
exit $status

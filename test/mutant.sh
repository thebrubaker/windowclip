#!/bin/bash
# A must-fail control: one literal swap in a copy of this checkout, then a suite on the copy.
#   test/mutant.sh <suite run.sh> <file> <find> <replace>
# <file> is relative to the repo root (app/… or cmd/…). The working tree's app/, cmd/ and src/
# are copied, so uncommitted code is what gets mutated. The swap must change exactly one line.
# Exit 0 only when the suite FAILS on the mutant (the control bites); 1 when it passes;
# 2 when the mutant could not be made.
set -uo pipefail
if [[ $# -ne 4 ]]; then
  echo "usage: test/mutant.sh <suite run.sh> <file> <find> <replace>" >&2
  exit 2
fi
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
suite="$1" file="$2" find="$3" replace="$4"
[[ -x "$suite" ]] || { echo "mutant: $suite is not an executable suite" >&2; exit 2; }
[[ -f "$REPO/$file" ]] || { echo "mutant: no $file in $REPO" >&2; exit 2; }

TREE="$(mktemp -d /tmp/wc-mutant.XXXXXX)"
trap 'rm -rf "$TREE"' EXIT
for d in app cmd src; do
  rsync -a --exclude build "$REPO/$d" "$TREE/"
done

FIND="$find" REPLACE="$replace" perl -0777 -i -pe '
  BEGIN { $f = $ENV{FIND}; $r = $ENV{REPLACE}; $n = 0 }
  $n = () = /\Q$f\E/g;
  s/\Q$f\E/$r/ if $n == 1;
  END { exit($n == 1 ? 0 : 3) }
' "$TREE/$file"
case $? in
  0) ;;
  3) echo "mutant: the find text must occur exactly once in $file" >&2; exit 2 ;;
  *) echo "mutant: could not edit $file" >&2; exit 2 ;;
esac

changed="$(diff "$REPO/$file" "$TREE/$file" | grep -c '^[<>]')"
if [[ "$changed" != 2 ]]; then
  echo "mutant: the swap changed $((changed / 2)) lines of $file, not exactly one" >&2
  diff "$REPO/$file" "$TREE/$file" >&2
  exit 2
fi
echo "== mutant: $file"
diff "$REPO/$file" "$TREE/$file" | sed 's/^/   /'

out="$TREE.out"
"$suite" "$TREE" >"$out" 2>&1
status=$?
fails="$(grep -E '^ *(FAIL|XPASS)' "$out")"
if [[ $status -ne 0 && -z "$fails" ]]; then
  echo "mutant: the suite exited $status with no FAIL line (did the mutant build?):" >&2
  tail -20 "$out" >&2
  rm -f "$out"
  exit 2
fi
rm -f "$out"
[[ -n "$fails" ]] && echo "$fails"
if [[ $status -ne 0 ]]; then
  echo "== bites: the suite failed on the mutant (exit $status)"
  exit 0
fi
echo "== DOES NOT BITE: the suite passed on the mutant"
exit 1

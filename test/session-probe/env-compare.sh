#!/bin/bash
# Is a quick take with no remote voice byte-for-byte today's recorder environment?
#   test/session-probe/env-compare.sh [tree] [base ref]
# Runs probe B's voice cases (SESSION_PROBE_CASES=voice) on the base ref (default
# 65f42ee, origin/main before remote voice), on the tree, and on the tree again.
# Each writes the environment its no-receiver quick take's recorder got. Only the
# values that differ by run are masked: the app's pid, WINDOWCLIP_ROOT and the probe's own two paths.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/../.." && pwd)"
TREE="${1:-$REPO}"
BASE_REF="${2:-65f42ee}"
WORK="$(mktemp -d /tmp/wc-env-compare.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT
mkdir "$WORK/base-tree"
git -C "$REPO" archive "$BASE_REF" app cmd | tar -x -C "$WORK/base-tree"

failures=0
check() {
  if [[ "$2" == 1 ]]; then echo "  PASS  $1${3:+: $3}"; else echo "  FAIL  $1${3:+: $3}"; failures=$((failures + 1)); fi
}
run() {
  mkdir "$WORK/$1"
  if ! SESSION_PROBE_ONLY=b SESSION_PROBE_CASES=voice SESSION_PROBE_ENV_OUT="$WORK/$1" "$HERE/run.sh" "$2" >"$WORK/$1.log" 2>&1; then
    check "probe B's voice cases pass on $1" 0 "$(grep -E '^FAIL' "$WORK/$1.log" | head -5)"
  fi
}
mask() {
  perl -0 -pe 's/^(RECORDER_EXCLUDE_PID|WINDOWCLIP_ROOT|STANDIN_ENV_DIR|SESSION_PROBE_ENV_OUT)=[^\0]*/$1=<masked>/' "$1" > "$1.masked"
  tr '\0' '\n' < "$1.masked" | grep -c '=<masked>$'
}

echo "== env-compare: $TREE against $BASE_REF"
run base "$WORK/base-tree"
run tree "$TREE"
run again "$TREE"
for d in base tree again; do
  f="$WORK/$d/quick-plain.env"
  if [[ -s "$f" ]]; then check "$d: the quick take's recorder environment was written" 1 "$(tr '\0' '\n' < "$f" | wc -l | tr -d ' ') entries, $(mask "$f") masked"
  else check "$d: the quick take's recorder environment was written" 0; fi
done
if [[ -s "$WORK/again/quick-plain.env.masked" ]]; then
  cmp -s "$WORK/tree/quick-plain.env.masked" "$WORK/again/quick-plain.env.masked" && same=1 || same=0
  check "A/A: two runs of the tree agree once masked, so the mask is enough" "$same"
fi
if [[ -s "$WORK/base/quick-plain.env.masked" && -s "$WORK/tree/quick-plain.env.masked" ]]; then
  cmp -s "$WORK/base/quick-plain.env.masked" "$WORK/tree/quick-plain.env.masked" && same=1 || same=0
  check "with no receiver, the tree's quick take gives its recorder $BASE_REF's environment, byte for byte" "$same" \
    "$(diff <(tr '\0' '\n' < "$WORK/base/quick-plain.env.masked") <(tr '\0' '\n' < "$WORK/tree/quick-plain.env.masked") | head -6 | tr '\n' ' ')"
fi
echo "env-compare: $failures failing"
exit $((failures == 0 ? 0 : 1))

#!/bin/bash
# The test suite, one command:  test/run.sh [--clickzoom]   (also `bun run test`)
#   session   the shipping SessionController and app Recorder against stubs
#   recorder  the real recorder binary on synthetic frames
#   identity  which folders, socket and log each copy resolves to (PLAN.md part D)
#   doctor    --doctor and `windowclip doctor` on fixtures (PLAN.md part E)
#   shortcut  the quick-take shortcut's Swift and TypeScript parsers on one table
#   paste     auto-paste's ⌘V key per layout and its rule; posts nothing
#   retention quick-take retention's ledger, checks and deletes, on scratch files
#   voice     remote voice's wire, clock sync and relay rules; no sockets
#   window    closing setup with a take live, the red button, and which pictures the
#             picker shows and keeps; shows nothing, reads no screen
#   mic       mics.json's parse and choice, and the recorder's pick; opens no mic
#   voice-loopback  a fake m3 → the relay → the real recorder, on socketpairs
#   voice-receiver  the mini's receiver on 127.0.0.1: link, guard, take sockets
#   voice-sender    the m3's sender: keepalive, cap, toggle and Screen Sharing gate, mic refusals
#   env-compare     a quick take with no receiver gives the recorder 65f42ee's env
#   clickzoom the Remotion render check; renders video, so only with --clickzoom,
#             and on stella or legion-tower rather than the m3
# Nothing here records a screen, launches the app or touches its socket.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
REPO="$(cd "$HERE/.." && pwd)"
clickzoom=0
for arg in "$@"; do
  case "$arg" in
    --clickzoom) clickzoom=1 ;;
    *) echo "usage: test/run.sh [--clickzoom]" >&2; exit 64 ;;
  esac
done

results=()
run() {
  local name="$1"; shift
  local start=$SECONDS
  echo "### $name"
  if "$@"; then results+=("pass  $name ($((SECONDS - start)) s)")
  else results+=("FAIL  $name ($((SECONDS - start)) s)"); fi
  echo
}

run session "$HERE/session-probe/run.sh"
run recorder "$HERE/recorder-suite/run.sh"
run identity "$HERE/identity-suite/run.sh"
run doctor "$HERE/doctor-suite/run.sh"
run shortcut "$HERE/shortcut-suite/run.sh"
run paste "$HERE/paste-suite/run.sh"
run retention "$HERE/retention-suite/run.sh"
run voice "$HERE/voice-suite/run.sh"
run mic "$HERE/mic-suite/run.sh"
run window "$HERE/window-suite/run.sh"
run voice-loopback "$HERE/voice-suite/loopback.sh"
run voice-receiver "$HERE/voice-suite/receiver.sh"
run voice-sender "$HERE/voice-suite/sender.sh"
run env-compare "$HERE/session-probe/env-compare.sh"
if [[ $clickzoom == 1 ]]; then
  run clickzoom bash -c "cd '$REPO' && bun run test/run-tests.ts"
fi

echo "### summary"
printf '  %s\n' "${results[@]}"
[[ $clickzoom == 1 ]] || echo "  skip  clickzoom (pass --clickzoom; heavy, run it on stella)"
for r in "${results[@]}"; do [[ $r == FAIL* ]] && exit 1; done
exit 0

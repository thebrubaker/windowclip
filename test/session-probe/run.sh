#!/bin/bash
# Regression probe for the session's request state and file safety.
#   test/session-probe/run.sh [tree]     (tree defaults to this checkout)
# Builds two probes from the tree's real SessionController (B adds its real
# app Recorder.swift) and runs them in a scratch dir. No app, no capture.
set -euo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
SRC="$TREE/app/Sources"
WORK="$(mktemp -d /tmp/wc-session-probe.XXXXXX)"
trap 'rm -rf "$WORK"' EXIT

if [[ -f "$SRC/Log.swift" ]]; then
  SHIM=("$HERE/shim-new.swift" "$SRC/Log.swift" "$SRC/AppSupport.swift")
else
  SHIM=("$HERE/shim-old.swift")
fi
if [[ -f "$SRC/Identity.swift" ]]; then
  "$TREE/app/identity.sh" swift > "$WORK/IdentityTable.swift"
  SHIM+=("$SRC/Identity.swift" "$WORK/IdentityTable.swift")
fi
if [[ -f "$SRC/StateFile.swift" ]]; then
  SHIM+=("$SRC/StateFile.swift"); STATE_CASE=("$HERE/a/state-case.swift")
else
  STATE_CASE=("$HERE/a/state-case-none.swift")
fi
if grep -q 'func backgroundsChanged' "$SRC/SessionController.swift"; then
  STATE_CASE+=("$HERE/a/icon-case.swift")
else
  STATE_CASE+=("$HERE/a/icon-case-none.swift")
fi
if [[ -f "$SRC/DevCommands.swift" ]]; then
  DEV_CASE=("$HERE/a/dev-case.swift" "$SRC/DevCommands.swift" "$SRC/ControlServer.swift")
else
  DEV_CASE=("$HERE/a/dev-case-none.swift")
fi
if grep -q 'partial-' "$TREE/cmd/recorder/main.swift"; then STANDIN=new; else STANDIN=old; fi
if [[ -f "$SRC/CaptureTarget.swift" ]]; then
  API=("$HERE/api-target.swift" "$SRC/CaptureTarget.swift"); STUB_RECORDER=("$HERE/stub-recorder.swift" "$HERE/stub-recorder-target.swift" "$HERE/a/screen-case.swift")
else
  API=("$HERE/api-window.swift"); STUB_RECORDER=("$HERE/stub-recorder.swift")
fi
if grep -q canRecordScreen "$SRC/SessionController.swift"; then
  GATE_CASE=("$HERE/a/gate-case.swift")
else
  GATE_CASE=("$HERE/a/gate-case-none.swift")
fi
if grep -q bringForward "$SRC/SessionController.swift"; then
  FRONT_CASE=("$HERE/a/front-case.swift")
else
  FRONT_CASE=("$HERE/a/front-case-none.swift")
fi
if grep -q 'func stayedBehind' "$SRC/SessionController.swift"; then
  FRONT_CASE+=("$HERE/a/access-case.swift")
else
  FRONT_CASE+=("$HERE/a/access-case-none.swift")
fi
if [[ -f "$SRC/PickerExit.swift" ]]; then
  FRONT_CASE+=("$HERE"/a/{exit,linger}-case.swift)
else
  FRONT_CASE+=("$HERE"/a/{exit,linger}-case-none.swift)
fi
if [[ -f "$SRC/QuickRecord.swift" ]]; then
  QUICK=("$SRC/QuickRecord.swift" "$HERE/quick-support.swift")
  [[ -f "$SRC/QuickShortcut.swift" ]] && QUICK+=("$SRC/QuickShortcut.swift")
  [[ -f "$SRC/HotkeyStepAside.swift" ]] && QUICK+=("$SRC/HotkeyStepAside.swift")
  QUICK_A=("$HERE/a/quick-case.swift")
  if grep -q quickEndsTake "$SRC/SessionController.swift"; then QUICK_A+=("$HERE/a/ends-case.swift"); else QUICK_A+=("$HERE/a/ends-case-none.swift"); fi
  QUICK_B=("$HERE/b/quick-case.swift" "$HERE/b/recents-case.swift")
else
  QUICK=(); QUICK_A=("$HERE/a/quick-case-none.swift" "$HERE/a/ends-case-none.swift"); QUICK_B=("$HERE/b/quick-case-none.swift")
fi
if [[ -f "$SRC/QuickRecord.swift" ]] && grep -q homeOverride "$SRC/QuickRecord.swift"; then
  HOME_A=("$HERE/home-support.swift" "$HERE/a/home-case.swift"); HOME_B=("$HERE/home-support.swift" "$HERE/b/home-case.swift")
else
  HOME_A=("$HERE/home-support-none.swift" "$HERE/a/home-case-none.swift"); HOME_B=("$HERE/home-support-none.swift" "$HERE/b/home-case-none.swift")
fi
if [[ -f "$SRC/AutoPaste.swift" ]]; then
  PASTE_A=("$SRC/AutoPaste.swift" "$HERE/a/paste-case.swift"); PASTE_B=("$SRC/AutoPaste.swift")
  if [[ -f "$SRC/HotkeyStepAside.swift" ]]; then PASTE_A+=("$HERE/a/paste-remote-case.swift"); else PASTE_A+=("$HERE/a/paste-remote-case-none.swift"); fi
else
  PASTE_A=("$HERE/a/paste-case-none.swift"); PASTE_B=()
fi
if [[ -f "$SRC/EventForwarder.swift" ]]; then
  EVENTS_B=("$SRC/EventForwarder.swift" "$HERE/b/events-case.swift")
else
  EVENTS_B=("$HERE/b/events-case-none.swift")
fi
if [[ -f "$SRC/QuickRetention.swift" ]]; then
  RETENTION_B=("$HERE/b/retention-case.swift")
else
  RETENTION_B=("$HERE/b/retention-case-none.swift")
fi
if [[ -f "$SRC/VoiceReceiver.swift" ]]; then
  VOICE_B=("$HERE/voice-support.swift" "$SRC"/Voice*.swift "$SRC/RemoteVoice.swift" "$HERE/b/voice-case.swift")
elif [[ -f "$SRC/QuickRecord.swift" ]]; then
  VOICE_B=("$HERE/voice-support.swift" "$HERE/b/voice-case-none.swift")
else
  VOICE_B=("$HERE/b/voice-case-none-quick.swift")
fi
if [[ -f "$SRC/PillMic.swift" ]]; then
  MIC=("$SRC/PillMic.swift" "$HERE/mic-pill-stub.swift"); MIC_A=("$HERE/a/mic-recorder-stub.swift"); MIC_B=("$HERE/b/mic-case.swift" "$HERE/b/esc-case.swift")
else
  MIC=(); MIC_A=(); MIC_B=("$HERE/b/mic-case-none.swift")
fi
if [[ -f "$SRC/MicPriority.swift" ]]; then
  MICLIST=("$SRC/MicPriority.swift"); MICLIST_A=("$HERE/a/miclist-recorder-stub.swift"); MICLIST_B=("$HERE/b/miclist-case.swift")
else
  MICLIST=(); MICLIST_A=(); MICLIST_B=("$HERE/b/miclist-case-none.swift")
fi

swiftc -swift-version 5 -o "$WORK/probe-a" "$HERE/stubs.swift" "${API[@]}" "${STUB_RECORDER[@]}" "${DEV_CASE[@]}" "${STATE_CASE[@]}" "${GATE_CASE[@]}" "${FRONT_CASE[@]}" "$HERE/a/main.swift" \
  ${QUICK[@]+"${QUICK[@]}"} "${QUICK_A[@]}" "${HOME_A[@]}" "${PASTE_A[@]}" ${MIC[@]+"${MIC[@]}"} ${MIC_A[@]+"${MIC_A[@]}"} ${MICLIST[@]+"${MICLIST[@]}"} ${MICLIST_A[@]+"${MICLIST_A[@]}"} "${SHIM[@]}" "$SRC/SessionController.swift" 2>"$WORK/build-a.log" || { cat "$WORK/build-a.log"; exit 2; }
swiftc -swift-version 5 -o "$WORK/probe-b" "$HERE/stubs.swift" "${API[@]}" "$HERE/b/main.swift" \
  ${QUICK[@]+"${QUICK[@]}"} "${QUICK_B[@]}" "${HOME_B[@]}" ${PASTE_B[@]+"${PASTE_B[@]}"} ${MIC[@]+"${MIC[@]}"} "${MIC_B[@]}" "${EVENTS_B[@]}" "${RETENTION_B[@]}" "${VOICE_B[@]}" ${MICLIST[@]+"${MICLIST[@]}"} "${MICLIST_B[@]}" "${SHIM[@]}" "$SRC/SessionController.swift" "$SRC/Recorder.swift" 2>"$WORK/build-b.log" || { cat "$WORK/build-b.log"; exit 2; }

mkdir -p "$WORK/a" "$WORK/b/root/cmd/recorder"
install -m 755 "$HERE/stand-in-recorder-$STANDIN.sh" "$WORK/b/root/cmd/recorder/recorder"

# A raw binary is the dev identity, so a quick take with no folder would land in
# ~/<dev name>; the probes aim it at scratch, and this proves they did.
DEV_HOME="$HOME/$(/usr/bin/plutil -extract dev.name raw -o - "$TREE/app/identity.json" 2>/dev/null || echo "Windowclip Dev")"
[[ -e "$DEV_HOME" ]] && dev_home_before=1 || dev_home_before=0

echo "== tree: $TREE (recorder stand-in: $STANDIN)"
status=0
# SESSION_PROBE_ONLY=a or b runs one probe: a mutant whose cases live in one runs in half the time.
if [[ ${SESSION_PROBE_ONLY:-a} == a ]]; then "$WORK/probe-a" "$WORK/a" -AppleLocale th_TH@calendar=buddhist || status=1; fi
if [[ ${SESSION_PROBE_ONLY:-b} == b ]]; then WINDOWCLIP_ROOT="$WORK/b/root" "$WORK/probe-b" "$WORK/b" || status=1; fi
if [[ $dev_home_before == 0 && -e "$DEV_HOME" ]]; then
  echo "  FAIL  the probes made $DEV_HOME in the real home"; status=1
fi
exit $status

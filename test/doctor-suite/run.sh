#!/bin/bash
# The doctor:  test/doctor-suite/run.sh [tree]
#   the app's --doctor on fixtures: a dead pid and a wrong process are flagged
#   stale, a live one is read; the bundled recorder's arch and minos; nothing
#   in the fixture changes. The CLI's doctor: runs --doctor only for a bundle
#   whose Info.plist has AppDoctor, and otherwise executes nothing.
# Writes only under a fresh /tmp directory.
set -uo pipefail
HERE="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
TREE="${1:-$(cd "$HERE/../.." && pwd)}"
WORK="$(mktemp -d /tmp/wc-doctor-suite.XXXXXX)"
fake=""
# shellcheck disable=SC2329  # called by the trap
cleanup() { [[ -n $fake ]] && kill "$fake" 2>/dev/null; rm -rf "$WORK"; }
trap cleanup EXIT
fail=0
pass() { echo "PASS  $1 — $2"; }
flunk() { echo "FAIL  $1 — $2"; fail=1; }
verdict() { local label="$1" detail="$2"; shift 2; if "$@"; then pass "$label" "$detail"; else flunk "$label" "$detail"; fi; }

APPDIR="$WORK/bin"; mkdir -p "$APPDIR/Contents/MacOS"
"$TREE/app/identity.sh" swift > "$WORK/IdentityTable.swift" || exit 2
swiftc -Onone -target arm64-apple-macosx15.0 "$TREE"/app/Sources/*.swift "$WORK/IdentityTable.swift" \
  -o "$APPDIR/app" 2>"$WORK/build.log" || { grep 'error:' "$WORK/build.log"; exit 2; }
cp "$TREE/cmd/recorder/recorder" "$APPDIR/Contents/MacOS/recorder"
echo "== tree: $TREE"

F="$WORK/fixture"
mkdir -p "$F/Logs" "$F/Backgrounds/Onlook"
echo png > "$F/Backgrounds/Onlook/1B.png"
printf '{"selected":"Onlook/1B.png"}' > "$F/background.json"
printf '[{"path":"/tmp/none.mp4","savedAt":1}]' > "$F/recents.json"
printf '%s\n' "2026-11-13T10:00:00.000-08:00 [session] take 4: recording → saved" \
  "2026-11-13T10:00:04.000-08:00 [session] take 4: saved → idle" > "$F/Logs/windowclip-dev.log"
state() { printf '{"pid":%s,"written":"x","build":"fixture","quickHotkey":"failed cmd+; (OSStatus -9878)","stepAside":"Screen Sharing is in front","session":{"phase":"recording","take":9,"next":{"output":"/o.mp4","outputFrom":"default"}}}' "$1" > "$F/state.json"; }
doctor() { "$APPDIR/app" --doctor --doctor-root "$F"; }

before="$("$HERE/snapshot.sh" "$F")"
state 999999
r="$(doctor)"
verdict "dead pid flagged stale" "$(jq -c .state <<<"$r")" \
  test "$(jq -r '.state.stale, .mode, .predicted, .phase' <<<"$r" | paste -sd, -)" == "true,files,true,idle"
verdict "files prediction: Desktop default, saved background" "$(jq -c .next <<<"$r")" \
  test "$(jq -r '.next.outputFrom, .next.background, .next.backgroundFrom' <<<"$r" | paste -sd, -)" == "default,Onlook/1B.png,saved"
state $$
r="$(doctor)"
verdict "a live pid of another program flagged stale" "$(jq -r .state.reason <<<"$r")" \
  grep -q "not $("$TREE/app/identity.sh" get dev executable)" <<<"$(jq -r .state.reason <<<"$r")"

# A stand-in process carrying the dev executable's name. (A copy of /bin/sleep
# is killed on launch: a platform binary's signature doesn't survive the copy.)
printf '#include <unistd.h>\nint main(void) { sleep(30); return 0; }\n' > "$WORK/standin.c"
clang -o "$WORK/$("$TREE/app/identity.sh" get dev executable)" "$WORK/standin.c" || exit 2
"$WORK/$("$TREE/app/identity.sh" get dev executable)" 30 & fake=$!
sleep 0.3
state "$fake"
r="$(doctor)"
verdict "a live state.json is read" "$(jq -c '{mode,phase,take,build}' <<<"$r")" \
  test "$(jq -r '.state.stale, .mode, .predicted, .phase, .take, .build' <<<"$r" | paste -sd, -)" == "false,live,false,recording,9,fixture"
if [[ -f "$TREE/app/Sources/QuickShortcut.swift" ]]; then
  verdict "a live state.json's quick hotkey is reported" "$(jq -r .quickHotkey <<<"$r")" \
    test "$(jq -r .quickHotkey <<<"$r")" == "failed cmd+; (OSStatus -9878)"
fi
if [[ -f "$TREE/app/Sources/HotkeyStepAside.swift" ]]; then
  verdict "a live state.json's step-aside is reported" "$(jq -r .stepAside <<<"$r")" \
    test "$(jq -r .stepAside <<<"$r")" == "Screen Sharing is in front"
fi
kill "$fake"; wait "$fake" 2>/dev/null; fake=""

want="$(lipo -archs "$APPDIR/Contents/MacOS/recorder") $(otool -l "$APPDIR/Contents/MacOS/recorder" | awk '/minos/{print $2}')"
have="$(jq -r '.recorder.slices[] | "\(.arch) \(.minos)"' <<<"$r")"
verdict "recorder arch and minos read from the file" "$have" test "$have" == "$want"
verdict "recorder sha256" "" test "$(jq -r .recorder.sha256 <<<"$r")" == "$(shasum -a 256 "$APPDIR/Contents/MacOS/recorder" | cut -d' ' -f1)"

rm "$F/state.json"; before="$("$HERE/snapshot.sh" "$F")"
doctor >/dev/null
after="$("$HERE/snapshot.sh" "$F")"
verdict "--doctor writes nothing in the fixture" "$(wc -l <<<"$after" | tr -d ' ') entries" test "$before" == "$after"
printf 'appended\n' >> "$F/Logs/windowclip-dev.log"
control="$("$HERE/snapshot.sh" "$F")"
verdict "control: the snapshot catches one appended line" "" test "$after" != "$control"
verdict "--doctor exits before the app starts" "" test ! -e "$F/state.json"

# The CLI: a bundle with AppDoctor runs its --doctor; one without is never executed.
cli() { (cd "$TREE" && bun src/cli.ts --dev doctor "$@"); }
mk() {  # mk <bundle> <has doctor>
  mkdir -p "$1/Contents/MacOS"
  "$TREE/app/identity.sh" plist dev "$TREE/app/Resources/Info.plist" "$1/Contents/Info.plist" fixture >/dev/null
  [[ $2 == yes ]] || plutil -remove AppDoctor "$1/Contents/Info.plist"
  printf '#!/bin/bash\ntouch %q\necho "{}"\n' "$WORK/ran-$(basename "$1")" > "$1/Contents/MacOS/$("$TREE/app/identity.sh" get dev executable)"
  chmod +x "$1/Contents/MacOS/"*
}
mk "$WORK/New.app" yes; mk "$WORK/Old.app" no
r="$(cli --root "$F" --app "$WORK/New.app")"
verdict "CLI runs --doctor when the plist has AppDoctor" "$r" test -e "$WORK/ran-New.app"
r="$(cli --root "$F" --app "$WORK/Old.app")"
verdict "CLI never executes a build without AppDoctor" "$(jq -r .why <<<"$r")" \
  test ! -e "$WORK/ran-Old.app" -a "$(jq -r '.mode, .phase, .next.backgroundFrom' <<<"$r" | paste -sd, -)" == "files,idle,saved"
rm -f "$WORK/ran-New.app"
r="$(cli --files --root "$F" --app "$WORK/New.app")"
verdict "CLI --files reads files only" "$(jq -r .why <<<"$r")" test ! -e "$WORK/ran-New.app" -a "$(jq -r .why <<<"$r")" == "--files"

# quick-record.json: a hand-edited shortcut the app can't use is reported, with the default in its place.
if [[ -f "$TREE/app/Sources/QuickShortcut.swift" ]]; then
  printf '{"enabled":true,"shortcut":"shift+;"}' > "$F/quick-record.json"
  r="$(doctor)"
  verdict "--doctor: a bad shortcut reads as the default, and says why" "$(jq -c .quickRecord <<<"$r")" \
    test "$(jq -r '.quickRecord.shortcut' <<<"$r")|$(jq -r '.quickRecord.shortcutProblem' <<<"$r" | grep -c 'shift+;')" == "cmd+shift+;|1"
  r="$(cli --files --root "$F" --app "$WORK/Old.app")"
  verdict "CLI --files: the same reading of the same file" "$(jq -c .quickRecord <<<"$r")" \
    test "$(jq -r '.quickRecord.shortcut' <<<"$r")|$(jq -r '.quickRecord.shortcutProblem' <<<"$r" | grep -c 'shift+;')" == "cmd+shift+;|1"
  printf '{"enabled":true,"shortcut":"cmd+;"}' > "$F/quick-record.json"
  r="$(doctor)"
  verdict "--doctor: a good shortcut is read as written" "$(jq -c .quickRecord <<<"$r")" \
    test "$(jq -r '.quickRecord.shortcut, (.quickRecord.shortcutProblem // "none")' <<<"$r" | paste -sd, -)" == "cmd+;,none"
  rm -f "$F/quick-record.json"
fi

# Where quick takes go: a folder per day under ~/<app name>, or the file's one folder; --doctor and the CLI agree.
if grep -q homeOverride "$TREE/app/Sources/QuickRecord.swift" 2>/dev/null; then
  qcli() { (cd "$TREE" && bun src/cli.ts --dev quick --root "$F" "$@" 2>/dev/null); }
  printf '{"enabled":true}' > "$F/quick-record.json"
  byday="$HOME/$("$TREE/app/identity.sh" get dev name)/<yyyy-MM-dd>"
  r="$(doctor)"; c="$(cli --files --root "$F" --app "$WORK/Old.app")"
  verdict "no folder: --doctor and the CLI both say a folder per day under ~/<app name>" \
    "$(jq -r .quickRecord.takesGoTo <<<"$r") | $(jq -r .quickRecord.takesGoTo <<<"$c")" \
    test "$(jq -r .quickRecord.takesGoTo <<<"$r")|$(jq -r .quickRecord.takesGoTo <<<"$c")" == "$byday|$byday"
  q="$(qcli --folder /tmp/wc-flat)"
  r="$(doctor)"
  verdict "quick --folder <dir>: every take in that folder" "$(jq -r .quickRecord.takesGoTo <<<"$r")" \
    test "$(jq -r .takesGoTo <<<"$q")|$(jq -r .quickRecord.takesGoTo <<<"$r")" == "/tmp/wc-flat|/tmp/wc-flat"
  q="$(qcli --folder default)"
  verdict "quick --folder default: back to the folder per day" "$(jq -c '{folder,takesGoTo}' <<<"$q")" \
    test "$(jq -r '.folder' "$F/quick-record.json")|$(jq -r .quickRecord.takesGoTo <<<"$(doctor)")" == "null|$byday"
  if grep -q parseList "$TREE/app/Sources/QuickShortcut.swift"; then
    qcli --shortcut 'command+;' --shortcut F19 >/dev/null
    verdict "quick --shortcut twice: a list in the file, both keys read by --doctor" "$(jq -c .shortcut "$F/quick-record.json")" \
      test "$(jq -c .shortcut "$F/quick-record.json")|$(jq -r .quickRecord.shortcut <<<"$(doctor)")" == '["cmd+;","f19"]|cmd+;, f19'
    qcli --shortcut 'cmd+;' >/dev/null
    verdict "quick --shortcut once: a plain string, as older builds read it" "$(jq -c .shortcut "$F/quick-record.json")" \
      test "$(jq -c .shortcut "$F/quick-record.json")" == '"cmd+;"'
    printf '{"enabled":true,"shortcut":["cmd+;","f21","f19"]}' > "$F/quick-record.json"
    r="$(doctor)"
    verdict "--doctor: a list keeps its good keys and names the bad one" "$(jq -c .quickRecord <<<"$r")" \
      test "$(jq -r '.quickRecord.shortcut' <<<"$r")|$(jq -r '.quickRecord.shortcutProblem' <<<"$r" | grep -c '"f21".*skipped')" == "cmd+;, f19|1"
    r="$(cli --files --root "$F" --app "$WORK/Old.app")"
    verdict "CLI --files: the same reading of the same list" "$(jq -c .quickRecord <<<"$r")" \
      test "$(jq -r '.quickRecord.shortcut' <<<"$r")|$(jq -r '.quickRecord.shortcutProblem' <<<"$r" | grep -c '"f21".*skipped')" == "cmd+;, f19|1"
  fi
  rm -f "$F/quick-record.json"
fi

# Auto-paste: whether it's on, and the grant as the running app saw it or as TCC.db has it.
# Never this process's own answer: run from a shell, that is the terminal's grant.
if [[ -f "$TREE/app/Sources/AutoPaste.swift" ]]; then
  printf '{"enabled":true}' > "$F/quick-record.json"
  r="$(doctor)"; c="$(cli --files --root "$F" --app "$WORK/Old.app")"
  verdict "files: the dev id has no Accessibility row, so on but not granted, and the summary says so" \
    "$(jq -c .autoPaste <<<"$r") | $(jq -c .autoPaste <<<"$c")" \
    test "$(jq -r '.autoPaste | "\(.on),\(.accessibility),\(.from)"' <<<"$r")|$(jq -r '.autoPaste | "\(.on),\(.accessibility),\(.from)"' <<<"$c")|$(jq -r .summary <<<"$r$c" | grep -c 'copied, not pasted')" \
      == "true,not granted,TCC.db|true,not granted,TCC.db|2"
  "$WORK/$("$TREE/app/identity.sh" get dev executable)" 30 & fake=$!
  sleep 0.3
  printf '{"pid":%s,"written":"x","permissions":{"accessibility":true},"session":{"phase":"idle","take":1,"next":{}}}' "$fake" > "$F/state.json"
  r="$(doctor)"
  verdict "live: the running app's own answer" "$(jq -c .autoPaste <<<"$r")" \
    test "$(jq -r '.autoPaste | "\(.on),\(.accessibility),\(.from)"' <<<"$r")" == "true,granted,the running app"
  kill "$fake"; wait "$fake" 2>/dev/null; fake=""; rm -f "$F/state.json"
  q="$(qcli --no-paste)"
  r="$(doctor)"
  verdict "quick --no-paste: off in the file, --doctor and the CLI" "$(jq -c .autoPaste <<<"$r")" \
    test "$(jq -r .paste "$F/quick-record.json")|$(jq -r .quickRecord.paste <<<"$r")|$(jq -r .autoPaste.on <<<"$r")|$(jq -r .quickRecord.paste <<<"$(cli --files --root "$F" --app "$WORK/Old.app")")|$(jq -r .summary <<<"$r" | grep -c 'not pasted')" \
      == "false|false|false|false|0"
  q="$(qcli --paste)"
  verdict "quick --paste: back on" "" test "$(jq -r .paste "$F/quick-record.json")" == "true"
  rm -f "$F/quick-record.json"
fi

echo "doctor suite: $([[ $fail == 0 ]] && echo "all pass" || echo failing)"
exit $fail

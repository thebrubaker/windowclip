# Windowclip: working in this repo

Windowclip is Joel's macOS menu bar app. It records a window, or a whole display, into a finished MP4. The repo has four parts:
- the Swift app (`app/`): session state machine, picker, pill, control socket;
- the ScreenCaptureKit recorder binary (`cmd/recorder/`);
- the Bun CLI (`src/cli.ts`);
- the Claude skill (`.claude/skills/windowclip/`).

`README.md` covers what the product does and its full debug flag list. **`PLAN.md`** is the testability program in progress: read it before starting a stage of that work.

The product name is not final; Joel will rename it again. The names live in **`app/identity.json`** (prod and dev). The app compiles them in through `app/identity.sh swift`, `build.sh` writes them into Info.plist, and the CLI reads the json. Spell new paths through `AppSupport` and `AppIdentity` (`app/Sources/AppSupport.swift`, `Identity.swift`), never as a new literal "Windowclip".

## Joel's installed app is not a test bench

Joel records his published work with `/Applications/Windowclip.app` every day. In November 2026 a session-state leak quietly sent two days of his takes to the wrong place.

- **Never** quit, relaunch, replace or install over `/Applications/Windowclip.app`. The lead schedules installs with Joel.
- **Never** send anything to its control socket, `~/Library/Application Support/Windowclip/control.sock`. That rules out `windowclip status`, `stop`, `cancel` or a recording without `--headless`, and `nc -U`. A request there can start a real recording on his screen and leave state behind.
- **Never run a second instance under his bundle id** (`io.digitalpine.windowclip`). That includes `app/build/Windowclip.app` and the `--debug-*` modes of it. It would write into his `recents.json` and log and grab Esc. (`ControlServer.start` now refuses a socket that answers, but nothing else is guarded.)
- **The test identity, Windowclip Dev** (`build.sh --dev`, `io.digitalpine.windowclip.dev`), has its own folders, socket, log, defaults and log subsystem, registers no hotkey (Esc included) and records no microphone. Only the prod bundle id maps to prod paths: a raw binary, a probe or an unknown bundle gets dev paths. It is still **not launched on the m3**: it puts a status item and maybe a setup window on Joel's screen and asks for its own Screen Recording grant. It runs on stella (`PLAN.md` part F).
- Anything that shows a window, takes focus, sends synthetic input or raises a permission, keychain or authorization prompt needs Joel's go, routed through the lead. That includes every `--debug-show` surface.
- Reading his files is fine: the log, `recents.json`, `background.json`, the bundle's plist and its signature.

## Build

Run these from the repo root. On the mini, `xcode-select -p` is CommandLineTools, whose `swiftc` can't load SwiftUI's macro plugin (`PillView.swift` fails with "SwiftUIMacros.StateMacro could not be found"): prefix builds and tests with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Every `swiftc` call names `-target …-apple-macosx15.0`. Without it, swiftc silently bakes the build machine's OS in as the binary's minimum. The plist's `LSMinimumSystemVersion` is only a claim; `LC_BUILD_VERSION` is what dyld enforces.

```sh
pnpm run build:recorder
otool -l cmd/recorder/recorder | grep -A4 LC_BUILD_VERSION
git restore cmd/recorder/recorder
```

`build:recorder` compiles every file in `cmd/recorder/` (`main.swift` is the entry point; `Sizing`, `Composer`, `Writer`, `FrameSource`, `Finalize`, `Audio`, `Events` and `Stream` hold the rest). `cmd/recorder/recorder` is a tracked binary. Commit it only when its source changed; otherwise restore it, as above. `app/build.sh` copies that binary into the bundle; it does not compile the recorder.

To check that the app bundle builds without Joel's signing identity (ad hoc signature):

```sh
WINDOWCLIP_SIGN_ID=- ./app/build.sh
otool -l app/build/Windowclip.app/Contents/MacOS/recorder | grep -A4 LC_BUILD_VERSION
app/build/Windowclip.app/Contents/MacOS/Windowclip --help
rm -rf app/build
```

- `--help` exits during argument parsing, before the app starts, so it is safe to run.
- **Don't launch that bundle.** It carries Joel's bundle id.
- Remove `app/build` when you're done, so LaunchServices doesn't hold a second copy of his identity.

The dev identity builds with `./app/build.sh --dev [--arch x86_64]` into `app/build/Windowclip Dev.app` (executable `WindowclipDev`). `--arch x86_64` compiles its own recorder for that arch instead of copying the tracked arm64 one. Info.plist carries `AppIdentityKind` and `AppBuildSHA`. To see what each bundle's plist will say without building:

```sh
app/identity.sh plist dev app/Resources/Info.plist /tmp/dev.plist && plutil -p /tmp/dev.plist && rm /tmp/dev.plist
```

The install build is plain `./app/build.sh`, which signs with the Developer ID in Joel's keychain. It belongs to the lead's install slot with Joel, because signing can raise a keychain prompt.

## Test

```sh
bun run test            # same as test/run.sh
```

About 6½ minutes on the mini (session about 300 s, recorder about 50 s), measured 2026-12-05. That is past the Bash tool's 180 s foreground limit, so run it in the background; it is also past a sub-agent's ~6 minute cap, so a sub-agent runs the parts one by one or hands the whole run to its lead. All of it runs in fresh `/tmp` directories. There is no app, no screen capture and no prompt. It runs:
- **session** (`test/session-probe/run.sh`, about 400 s on the mini on 2026-12-15: probe A 224 s, probe B 180 s; a sub-agent runs the halves with `SESSION_PROBE_ONLY=a` and `=b`; `SESSION_PROBE_ONLY=b SESSION_PROBE_CASES=recents`, about 50 s, runs what enters Recent Recordings alone): compiles the shipping `SessionController.swift` and `Recorder.swift` against stubs and a stand-in recorder script.
- **recorder** (`test/recorder-suite/run.sh`, about 35 s on the mini): builds `cmd/recorder/*.swift` and drives the real binary, muted, on synthetic frames (`RECORDER_SOURCE=synthetic[:WxH]`). It covers size math, the codec and keyframe interval (`RECORDER_CODEC`, `RECORDER_KEYFRAME_S`; plain takes must stay H.264 with ~1 s keyframes), partial→rename, replacing a file, SIGUSR2 discard, duration, handshake and gate, and the events sidecar (`events.swift`: `RECORDER_POINTER_SOURCE=synthetic:<W>x<H>` circles a white square through the frames, and the sidecar must sit on it). Frame n carries n as a barcode; display takes reach the file unscaled, so the suite reads the first frame's number back. Audio uses `RECORDER_AUDIO_SOURCE=synthetic:tone[:<dBFS>]|synthetic:silence` in place of the mic, which is then never opened: the `windowclip:level` lines are checked against the file's own audio RMS, and the `mic open`/`mic none`/`mic silent` lines are checked too. `stream.swift` covers `RECORDER_AUDIO_SOURCE=stream:<socket>`, another machine's voice relayed by the app: the suite listens on a unix socket and sends packets stamped on the host clock, up to 200 ms late, with tone bursts at known times. Each burst must land within 15 ms of its time from the first frame (a 20 ms shift reads as 20 ms), through a late start, a 0.6 s gap, the stop and a dropped sender; the track must start and end with the video. Two mutants bite: placing packets by arrival order (`abs(index - next) <= Self.snap {` → `true {`) and gating them on arrival (`recorder.appendStreamAudio(buffer)` → `recorder.handleAudio(buffer)`), both in `cmd/recorder/Stream.swift`.
- **identity** (`test/identity-suite/run.sh`, about 2 s): the bundle id → identity → paths mapping (prod, dev, none, unknown and near-misses), a raw binary and dev/unknown bundles reporting their real paths, `ControlServer` refusing a live socket and clearing a stale one, the plists `identity.sh` writes, and the CLI's `--dev`. The prod id is checked through the mapping only; nothing under Joel's bundle id is run.
- **doctor** (`test/doctor-suite/run.sh`, about 10 s): `--doctor` on fixtures (a dead pid and a wrong process flagged stale, a live state read, the recorder's arch, minos and sha, nothing in the fixture changed, with a control that catches one appended line), and `windowclip doctor` running `--doctor` only for a bundle whose plist has `AppDoctor`.
- **shortcut** (`test/shortcut-suite/run.sh`, a second or two): the quick-take shortcut's Swift parser (`QuickShortcut.swift`) and its CLI twin (`src/shortcut.ts`) against two shared tables (`cases.json` for one key, `lists.json` for the string-or-list `"shortcut"` value), plus key codes, the system-shortcut clash and the launch report. Change both parsers and the tables together. It also covers the step-aside rule (`HotkeyStepAside.swift`): while Screen Sharing (`com.apple.ScreenSharing`) is the front app, the app lets go of ⌥⌘R and the quick-take keys so the window forwards them to the other Mac, unless a take of this Mac's is picking, counting down or recording. Three mutants bite: always holding, ignoring a live take, and matching near-miss bundle ids. The AppKit side (the front-app observer in `AppDelegate`, Carbon unregistering and registering again) is proven only by a keypress on a real Mac; its log lines are `hotkeys stepped aside (…)` and `hotkeys back (…)`, and `state.json` carries `stepAside`.
- **paste** (`test/paste-suite/run.sh`, a few seconds): auto-paste's pure parts (`AutoPaste.swift`): which key types ⌘V in installed layouts (US, Dvorak, Dvorak-QWERTY ⌘, read from the layout data; none switched on), the held-modifier check and the paste rule, including no paste while Screen Sharing is the app in front (the text stays on the clipboard; mutant: the rule's line switched off). It posts no keystroke and asks macOS for nothing. The session probe drives the rule through `SessionController` with stub effects; a real ⌘V landing, macOS's Accessibility alert and the grant applying without a relaunch are proven only on Joel's screen.
- **retention** (`test/retention-suite/run.sh`, about 7 s): quick-take retention (`QuickRetention.swift`) on files it makes in scratch, with every pass handed the scratch folder. It covers the `keepVideosDays` parse, the `<stem>.txt` transcript and the ledger line, 72:01 versus 71:59, and what keeps a video: not in the ledger, outside the quick-take folder (a Desktop recording, a day folder that links elsewhere), the target of `latest.mp4`, open or mapped by another process (`holder.c`), replaced at the same path, no transcript, an unreadable ledger, a failed open-file scan. Its last check runs the real process scan on this Mac. Five mutants bite: the ledger swapped for a folder scan, and each of the open-file, link, folder and transcript checks switched off. `recents.swift` covers `RecentRecordings.swift` opening a list that an older build put quick takes in (DIG-3079): they leave the list and the file, no video is touched, and lookalikes, a clean list and an unreadable file stay as they are. Four mutants bite: never rewriting the file, always rewriting it (`RecentRecordings.swift`), and the home or the name half of `namesQuickTake` (`QuickRecord.swift`).
- **voice** (`test/voice-suite/run.sh`, about 3 s): remote voice's pure parts, from `app/Sources/Voice*.swift`, with seeded randomness and no sockets. The wire between the sender (the m3) and the relay (the mini): every message round trips, split one byte per read or at random, and a link ends on a first frame that isn't a hello, a wrong magic or version, a frame claiming more than 64 KiB, or a payload too short for its type. The clock estimator, on simulated pings: within 3 ms on a 5-6 ms round trip with 40% of pongs queued 5-40 ms behind audio, at 200 ppm over 10 minutes (8 seeds) and 30 ppm over 3. The relay core: audio waits for a sync and is then stamped where it was spoken, a new epoch (the m3 slept) re-syncs before anything is relayed, a link back under the same epoch keeps its sync, an epoch already left is dropped, a lost sender is an `L` to the recorder and the take reopens on the sender's return, and held audio is capped at 1 s. The mic-rate meter reads a known ppm back, and the take's `voice rate:` line adds the sender clock's rate to it. Eight mutants bite: keeping a split frame (`VoiceWire.swift`), the length cap, the queued-bucket filter, the rate fit and the restamp sign (`VoiceClock.swift`), the re-sync on a new epoch, releasing held audio and the rate line's sum (`VoiceRelay.swift`).
- **voice-loopback** (`test/voice-suite/loopback.sh`, about 50 s): end to end on this Mac with no network. A fake m3, 12345 s ahead, 200 ppm fast, its mic 300 ppm fast, with a tone in place of the mic, talks over a socketpair link with LAN-like delays to the shipping `VoiceRelay`, which feeds the tree's real recorder on synthetic frames. After 25 s warming the link, four 3 s takes: aligned (bursts within ±15 ms, and the `voice rate:` line reads 300 ppm within 30), a control whose pts run 20 ms late (reads as 20 ms; the lie must start with the take, because the recorder's 20 ms snap absorbs a smaller step mid-take), the link cut for 0.4 s mid-take, and the m3 asleep for 0.4 s (its clock stops; a new epoch). Expect about +1 ms on every burst: the link's legs differ by 2 ms and ping timing can't see that. Two mutants bite, both in `VoiceRelay.swift`: closing the recorder's socket when the sender is lost, and skipping the re-sync on a new epoch.
- **voice-receiver** (`test/voice-suite/receiver.sh`, about 5 s): the mini's side of remote voice (`VoiceReceiver.swift`) on 127.0.0.1, with a real `VoiceSender` linked over TCP (silence for a mic) and a stand-in recorder on the take's unix socket. On the mini a linked sender is the whole rule: the m3 links only while its Screen Sharing app runs (B3b). A netstat guard on port 5900 was tried and removed: macOS shows this Mac's TCP sockets only to some callers, and a binary that isn't Apple's (or a process it spawns, netstat included) sees none. `ScreenSharingCheck` stays as an optional extra check the app doesn't set. It covers where the receiver may listen (loopback or the tailnet's 100.64/10 only; its refusal is tested on 192.0.2.1, an address on no interface, so a mutant can't open a real listener), a peer not on `allow` refused, `linked` following the link, and each quick take: no sender gives this Mac's mic with the reason, a linked sender gives `stream:<socket>`, the take's rate and sender-lost lines carry its take number, and a recorder that never connects leaves no socket behind. Five mutants bite, all in `VoiceReceiver.swift`: the extra check skipped, the linked check skipped, the `allow` check skipped, the abandoned take not cleaned up, and the bind rule skipped.
- **voice-sender** (`test/voice-suite/sender.sh`, about 13 s): the m3's side of remote voice. `VoiceSender` against a scripted relay on a socketpair, with a spy for the mic and a 0.5 s keepalive and 1 s cap: `open` starts the mic and a second `open` of that take doesn't; `close` stops it; the cap stops it with the link up, sends the relay a lost reason and the capped take can't reopen; a mic that stops by itself is a lost; a relay that stops pinging closes the mic and the link; a mic buffer still in flight after the link closed writes nothing into the socket that took its fd number. `VoiceLink` against a real `VoiceReceiver` on 127.0.0.1: no link is tried until the toggle is on and Screen Sharing runs; the mic opens only for a take; Screen Sharing quitting mid-take drops the link and the recorder hears why; a receiver that comes back is relinked; a target off loopback and the tailnet is refused (with a stub connector, so nothing leaves the Mac), and a missing receiver is retried at 0, 1 and 3 s, logged once. `MicVoiceCapture` is never started: its refusals (a dev build, no grant; it never asks) and its buffer conversion (48 kHz mono Int16 in, the rest refused) are tested as functions. Eleven mutants bite: the toggle and Screen Sharing gates and the drop on either (`VoiceLink.swift`), the target rule and the retry pause, the keepalive, the cap, the capped take's reopen and the closed-link write (`VoiceSender.swift`), and both refusals (`SendVoiceMic.swift`). The pure suite (`run.sh`) also covers the sender's epoch (`VoiceEpoch`, mutant: no 1 ms hysteresis) and `remote-voice.json`'s role (mutant: both roles accepted).
- **env-compare** (`test/session-probe/env-compare.sh [tree] [base ref]`, about 90 s): runs probe B's remote-voice cases alone (`SESSION_PROBE_ONLY=b SESSION_PROBE_CASES=voice`) on `65f42ee` (origin/main before remote voice), on the tree and on the tree again. The stand-in recorder writes the environment it was given (`STANDIN_ENV_DIR`), with a `RECORDER_AUDIO_SOURCE` inherited from the app. A quick take with no receiver must give its recorder the base's environment byte for byte, once the app's pid, `WINDOWCLIP_ROOT` and the probe's own two paths are masked; the A/A run shows that mask is enough. Two controls bite, both in `Recorder.swift`: setting `RECORDER_AUDIO_SOURCE` on every take, and stripping the inherited one. Inside probe B, the same cases check that a receiver with no sender, or a sender the extra check turns down, is still byte for byte today's environment, and that only a linked sender puts `stream:<socket>` in place of the inherited value. Two `SessionController.swift` mutants bite there: asking the receiver on a window take, and not ending the voice take.
- **mic** (`test/mic-suite/run.sh`, about 5 s): the mic list (`MicPriority.swift`), the app's read of `mics.json` (`MicInputs.swift`, pointed at scratch paths) and the recorder's pick of the device it opens (`cmd/recorder/MicPick.swift`), on stand-in devices. It covers the parse and its refusals, the first listed mic winning whatever order macOS lists inputs in, a listed model or transport that must match (a Bluetooth input with the lav's name is not the lav), no file meaning the system default without listing devices, a broken or unreadable file meaning no mic, and a `RECORDER_MIC` that is gone never falling back to the default. Its one real CoreAudio call lists inputs and starts no IO. Five mutants bite: the model check, the transport check and the list order (`MicPriority.swift`), an unreadable file read as no file (`MicInputs.swift`), and a missing mic falling back to the default (`MicPick.swift`). Opening the chosen device (`FrameSource.swift`) is never run in a suite, because a mutant there would open the real mic: Joel's first take after install proves it (`recorder: mic Shure MV7` in the log). Probe B's mic-list cases (`SESSION_PROBE_ONLY=b SESSION_PROBE_CASES=miclist`, about 25 s) drive it through `SessionController`: a listed mic's ID reaches the recorder in place of an inherited one and its label reaches the pill, a quick take with none connected starts no recorder and beeps, a window take still records with "No mic", and another Mac's voice skips the list. Six mutants bite there (the refusal, the voice skip, the inherited strip and the ID in `Recorder.swift`, the label, the window take's warning). The probe is the dev identity, so every recorder gets `RECORDER_NO_AUDIO=1` whatever the list says; that variable proves nothing there.
- **window** (`test/window-suite/run.sh`, about 20 s once built): the shipping `PillController`, `SetupController` and `PickerController` with AppKit's show, focus and hide calls replaced, so nothing appears. Closing setup must keep the pill of a take that is starting, counting down or recording, and still take every other pill with it; closing setup with the red button five times must never free its window. Choosing by pointing is tested in two files. `desk.swift` holds the rules (`Pointing.swift`): which window or display a point lights, what counts as hidden, the bar's buttons, the spread's layout and the arrow keys, on a made-up desktop of two displays. `picker.swift` drives the shipping panels on that desktop and draws them into a bitmap to see what each point shows. It answers every ScreenCaptureKit call itself, so no screen is read and macOS is asked for nothing; a call it doesn't answer stops the suite. Pictures are one flat colour per opening, so a late one is caught by its colour, and the pixels' own release says each is freed when the spread closes. `front.swift` checks how a picked window comes to the front (`WindowRaiser.swift`), on a made-up order of windows: the shipping code decides and the test answers for macOS, so the Accessibility calls themselves are not tested here. The suite also covers every way choosing ends, and a child process that hangs its main thread to prove the app quits instead of holding the screen. Don't add a file here whose name differs from an app source only by case: their object files collide.

**No suite records a real window**, because that needs Screen Recording and a window on screen. A change to `windowCaptureSetup` (`cmd/recorder/FrameSource.swift`) needs one real window take before it is installed. In December 2026 every suite passed on a version whose window takes all aborted with `CGS_REQUIRE_INIT`: the `NSScreen.main` call there looks unused, but it starts the window server connection.

Each part takes a tree argument, so a comparison can run the same suite on another commit. Run the suite before and after any `SessionController`, `Recorder` or `cmd/recorder` change.

**Known failures** print `XFAIL` and don't fail the suite. When a fix makes one pass it prints `XPASS` and fails the suite until the mark is removed.

Every comparison needs a positive control. The session suite must **fail** on `3fe3170`, the tree with the DIG-2652 leak:

```sh
rm -rf /tmp/wc-3fe3170 && mkdir /tmp/wc-3fe3170
git archive 3fe3170 app cmd | tar -x -C /tmp/wc-3fe3170
test/session-probe/run.sh /tmp/wc-3fe3170 || echo "failed, as it must"
rm -rf /tmp/wc-3fe3170
```

The recorder suite must fail "partial renamed" on a copy of `cmd/recorder` whose `Finalize.swift` skips the `rename`:

```sh
test/mutant.sh test/recorder-suite/run.sh cmd/recorder/Finalize.swift 'guard rename(partial.path, outputPath) == 0 else {' 'guard true else {'
```

`test/mutant.sh <suite run.sh> <file> <find> <replace>` copies the working tree's `app/`, `cmd/` and `src/`, makes one literal swap (refused unless it changes exactly one line), runs the suite on the copy and exits 0 only when the suite fails. A suite that exits without a FAIL line (a mutant that didn't build) is reported, not counted as a bite. Make one mutant per invariant you add. A session mutant whose cases live in one probe can run just that probe: `SESSION_PROBE_ONLY=a test/mutant.sh test/session-probe/run.sh …` (about 3 minutes instead of 5; three run side by side on the mini). A recorder mutant can run just its cases the same way: `RECORDER_SUITE_ONLY=stream test/mutant.sh test/recorder-suite/run.sh …` runs the cases whose name starts with `stream` (about 15 s for one case instead of 45 s for all). A prefix that matches no case fails the run, so a typo can't pass as a bite. The full suite is still the gate.

Recordings are lossy, so compare output by PSNR against an A/A floor, never at zero. On the m3, 2 s synthetic window takes read 35.8-42.3 dB against each other, and a 0.5% padding change reads 27.4 dB.

## Debug

The app writes one line per take saying where its output and background came from (`from: request|default|saved`), plus every phase change, control request and recorder stderr line:

```sh
bun run src/cli.ts log -n 20
```

That reads `~/Library/Logs/Windowclip/windowclip.log`; `--dev` reads the dev copy's, and `bun run src/cli.ts [--dev] paths` prints which app, folder, socket and log the CLI talks to; the status menu's Reveal Log opens the same file. For anything before a log line existed, the unified log gives per-pid lifetimes:

```sh
/usr/bin/log show --style compact --last 30m --predicate 'process == "Windowclip" OR process == "recorder"' | tail -40
```

**What does choosing a window look like?** `app/tools/picker-render/run.sh <out-dir>` draws the shipping highlight, spread and bar over a made-up desktop, one 2x PNG per state. Like `pill-render`, it runs offscreen: no panel, no app, no screen capture, no prompt.

**What does the pill look like?** `app/tools/pill-render/run.sh <out-dir>` compiles the real `PillView`, `PillMic`, `MicSegment`, `Theme` and `KbdChip` with `ImageRenderer` and writes each pill state as a 2x PNG, plus `sheet.png` (every state over a dark and a light backdrop). It runs offscreen: no window, no app instance, no screen capture, no prompt, so it is safe on Joel's machine. Add a state by adding a `Shot` in its `main.swift`. It carries its own copy of `SessionSource`, because the real one lives in `SessionController.swift`. Write the output to `~/Scratch/windowclip/<date>-<job>/`.

**What will the next recording do?** `bun run src/cli.ts [--dev] doctor` prints JSON: phase, the request in flight and the next take's output and background with their `from:`, recents, the bundled recorder (arch, minos, team, sha256) and TCC rows. A build whose Info.plist has `AppDoctor` answers through its own `--doctor`, which reads `state.json` (published by the app at every phase change) and exits before the app starts. An older build is never executed: the CLI reads the files and labels the result `predicted`. `--files` forces that. Both write nothing and never touch the socket; on Joel's machine they are read-only by rule (PLAN.md ruling 2).

What the installed app is, read-only:

```sh
plutil -p /Applications/Windowclip.app/Contents/Info.plist | grep -E 'CFBundleIdentifier|CFBundleShortVersionString|CFBundleVersion'
codesign -dr - /Applications/Windowclip.app
otool -l /Applications/Windowclip.app/Contents/MacOS/recorder | grep -A4 LC_BUILD_VERSION
pgrep -lx Windowclip
sqlite3 -readonly "/Library/Application Support/com.apple.TCC/TCC.db" "select service, client, auth_value from access where client like 'io.digitalpine.%'"
```

The TCC read needs Full Disk Access, which cmux has. `auth_value` 2 means allowed.

## Identity and TCC

- Grants follow the **bundle id plus the signing identity.** A Developer ID build that keeps the same bundle id keeps its grants across rebuilds. Ad hoc signing, or a new bundle id, means asking for every permission again.
- Running `Windowclip.app/Contents/MacOS/Windowclip`, or the recorder, from a shell makes the terminal the responsible process. TCC then checks the **terminal's** grants. So a take that worked from a shell proves nothing about the app's own grant, and a recording started over plain ssh is refused.
- `HOME=/tmp/x` does **not** move `~/Library/Application Support` (measured 2026-11-13). Instances can only be kept apart by name.
- The process name is `Windowclip` (the dev copy's is `WindowclipDev`).
- **Dev-only socket commands:** `toggle`, `quick` and `pick` (`{"command":"pick","windowId":N}`, only while choosing) call what ⌥⌘R, ⌘⇧; and a click on a window call (`app/Sources/DevCommands.swift`). The prod build answers them `unknown_command`, except `quick` when it was launched with `--quick-socket` (that launch only; a take with no countdown has no veto, so the normal prod socket never starts one). The recorder runs as `recorder`, a child of the app, with handshake lines on its stdout.
- **Auto-paste needs Accessibility, and only the app's own process can say whether it has it.** `AXIsProcessTrusted()` from a shell, a probe or `--doctor` reports the terminal's grant (cmux holds it), so the doctor relays `permissions.accessibility` from `state.json` or reads TCC.db, never asks itself. `SessionEffects` paste fields are inert until `.live(pastes:)`; the dev identity never pastes.
- **A picked window comes to the front through Accessibility if the app has it, and it never asks.** `_AXUIElementGetWindow` (private, looked up at run time) is the only link from a window number to its Accessibility element. Without the permission or that call, `WindowRaiser` can only bring the app forward, and the app chooses which window leads. Tried on macOS 26.7 without the permission: `_SLPSSetFrontProcessWithOptions` makes the app active and leaves its windows where they were, `SLPSPostEventRecordTo` is refused (1002), `SLSOrderWindow` is refused with or without it (1000).
- **Quick record (⌘⇧;, DIG-2822)** reads `quick-record.json` in the support folder (`windowclip [--dev] quick`; `--root <dir>` for a scratch copy). The hotkey registers at launch only when it's on. Its after-stop command runs as the app's child, so macOS attributes any protected access it makes to the app. `SessionController.effects` (clipboard, sounds) is inert until the app installs `.live`: a probe never writes the real clipboard.

## Traps

- **A stray `.build/` after a commit** comes from Joel's global hook `~/.git-hooks/prepare-commit-msg`, which runs `swift package --build-path .build/lefthook …`. It is gitignored.
- **In zsh, `log` is a builtin.** A bare `log show …` fails with "too many arguments", so call `/usr/bin/log`. And `process == "Windowclip"` also matches any copy of the binary run from a shell (an ad hoc build's `--help` shows up there), so tell instances apart by pid.
- **`RECORDER_BG_IMAGE` only works on the `--headless` route.** App takes get their background from `SessionController`, and the app's `Recorder.prepare` overwrites that variable.
- **Run any recording from your own shell muted.** It needs a brief that allows it. Set `RECORDER_NO_AUDIO=1`, and remember the CLI also plays sounds through `afplay`. Write only under a fresh `/tmp` directory and delete it afterwards: the file holds whatever was on Joel's screen.
- **The recorder writes `.<name>.partial-<pid>.mp4`** beside the output and renames it into place only on success. SIGUSR2 discards the take. Keep that contract: no code path deletes a file at the output path.
- **The recorder's exit codes:** 0 saved, 1 failed, 2 discarded (SIGUSR2), 3 stopped before its first frame (nothing written), 64 usage. If its parent dies, it saves the take, so a stray recorder from a killed shell keeps recording until it gets a SIGTERM or the disk falls under 2 GB free. Look before you kill it: by literal pid, SIGTERM saves it.
- **A recorder whose output is piped to a reader that exits** used to die by SIGPIPE before saving. It now ignores SIGPIPE and writes through `write(2)`. Keep `FileHandle.standardError.write` out of `cmd/recorder`: it raises on a closed pipe.

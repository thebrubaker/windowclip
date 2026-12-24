# Quick record (⌘⇧;): plan, rulings and stage log — DIG-2822

Branch `feat/record-hotkey`, worktree `~/Code/stage-studio-record-hotkey`, from `origin/main` `38f758c`.
A fresh engineer starts here plus the code. Read `CLAUDE.md` first.

## Follow-on: quick-take encoding (branch `feat/quick-take-encoding`, worktree `~/Code/stage-studio-quick-encoding`, off `9205259`)
Joel, 2026-12-15, asked for quick takes to be "optimized" for size and left the setting to us. A study that morning (ffmpeg VideoToolbox re-encodes of four of his takes) found most of every take is keyframes, about one a second. The lead's rulings: quick takes get a keyframe every 10 s in H.264 by default (proxy 0.55× the size); HEVC is opt-in, because on near-still synthetic frames the recorder's HEVC came out larger than its H.264 and the study's proxy had no B-frames where the recorder's files do. The lead will trial HEVC on Joel's real takes and compare MB/min.
- **Chain:** `quick-record.json` `"codec": "hevc"` (anything else, or absent: H.264; CLI `quick --codec h264|hevc`) → `QuickRecordSettings.encoding` (codec plus `keyframeSeconds` 10) → `SessionRequest.encoding` (quick takes only; nil for every other take) → `Recorder.prepare(encoding:)` → env `RECORDER_CODEC` and `RECORDER_KEYFRAME_S`, set or removed for every take, as `RECORDER_MAX_SIDE` is → `AVVideoMaxKeyFrameIntervalDurationKey` and the codec in `Writer.swift`.
- **Hardware:** HEVC is used only where `hardwareEncoderAccepts(.hevc, …)` says this Mac encodes it in hardware at the output size; otherwise H.264 and the line `no hardware HEVC encoder for WxH, using H.264`. Frame size is still chosen by the H.264 check, as before.
- **Log:** the take line ends `codec=<h264|hevc> keyframe=10s` for a quick take; the recorder's stderr says what it actually used: `video <codec>, keyframe every <n> s` (`encoder default` for other takes).
- **Proof:** recorder suite `encoding` (12 s synthetic display takes read sample by sample: plain = avc1 with ~0.97 s gaps; h264 and hevc at 10 s = avc1 / hvc1 with one 9.9 s gap; bad values exit 64) and the codec-choice math; session probe A (settings parsing, the quick take's encoding, none for the next ⌥⌘R take) and B (the real Recorder.swift: the stand-in sees `codec=h264 keyframe=10` for a quick take and `none` for an ordinary one, even with both inherited). Not proven: size and legibility on Joel's real screen, which is the lead's trial.

## Follow-on: retention (branch `feat/quick-take-retention`, worktree `~/Code/stage-studio-retention`, off `3d3701a`)
Joel, 2026-12-15: quick-take videos aren't needed past three days; transcripts are. The lead's rulings that day: a ledger is the cutoff, `<stem>.txt` is the transcript, `keepVideosDays` is off when absent, and videos are deleted, not moved to the Trash (the Trash frees no space). Deleting takes from before this build waits on Joel's own OK, so the app never deletes them; the PA clears that backlog by hand once he gives it.
- **Transcript:** after a quick take's after-stop command succeeds, what it printed is written beside the take as `<stem>.txt` (`writeTranscript`, atomic). No command, a failed command or a cancel writes none.
- **Ledger:** that take then gets one line in `<support>/quick-takes.jsonl` (video, transcript, events sidecar, save time, inode, size) through `SessionEffects.keep`, inert unless the app installs it. Only takes in the ledger are ever deleted, so no take recorded before this build, no Desktop recording and nothing without a transcript is a candidate.
- **A pass** (`QuickRetention.prune`) runs a minute after launch, every 6 hours, and after each kept take; it reads `keepVideosDays` each time. A take's video and events sidecar go when all of these hold: saved at least `keepVideosDays` × 24 h ago; still the same file (lstat, inode and size); an `.mp4` in a `<yyyy-MM-dd>` folder whose real path is in the real quick-take home; a non-empty transcript beside it; no symlink in the home points at it (`latest.mp4`); no process has it open or mapped. A take whose file is gone, changed or outside the home leaves the ledger and nothing is deleted. Lines that don't parse are kept as they are.
- **Open files:** `OpenFiles.scan` reads every process's descriptors and file-backed mappings through libproc (about 0.3 s on the mini, 1,300 processes). Processes of other users (root and system accounts, about 370) refuse with EPERM and are skipped and counted; processes that exit mid-scan are ignored. The pass deletes nothing if the process list can't be read or one of this user's own processes can't be inspected. The scan runs only when a take is otherwise due.
- **Log:** `[retention]` lines: the setting at launch, `removed <video> (saved …, N MB) and its events sidecar; its transcript stays`, and a summary per pass (always on the timer, after a take only when something was removed or kept).
- **Setting and doctor:** `windowclip quick --keep-videos <days>|forever`; `--doctor` and `windowclip doctor` report `retention` (ledger, takes, oldest, due by age).
- **Proof:** `test/retention-suite/run.sh` and five mutants (CLAUDE.md, Test). The `finishQuick` hook is in the session probe (`b/retention-case.swift`): a transcribed take writes `<stem>.txt` equal to what was copied and makes one `keep` call; a cancel during Transcribing, a failed command and no command make neither. The mutant `guard outcome.ok else {` → `guard true else {` fails it. Not yet proven, on Joel's machine: the app's own scan (the suite ran it from a terminal), his first deletions three days after install, and a real player or agent holding a take.

## Follow-on: Esc cancel and the mic HUD (branch `feat/quick-cancel-hud`, worktree `~/Code/stage-studio-quick-hud`, off `ed90899`)
Joel, 2026-12-02: Esc should cancel an unwanted quick take, with nothing copied to the clipboard. He also wants to see while a take runs that his voice is being captured, with the recording itself kept clean.
- Rulings (lead, 2026-12-02): the meter goes on quick takes only (⌥⌘R later, if he wants it). Cancel moves the take to the Trash, not destroy. The pill shows the device the recorder actually opened, with no expectation of which mic it should be. No live transcript; that's an open question for Joel. The pill-absence check happens at the test drive (no looking at his old takes). Esc (stage 2) waits for Joel's yes: quick takes are display takes, and on 2026-11-12 (`f4ef08f`) he ruled that display takes leave Esc alone.
- Stages: 2 Esc cancel (done, see "Stage 2 as built"), 3 recorder level and mic lines (done), 4 the pill meter UI (done, see "Stage 4 as built"), 5 install and test drive with Joel.

### Stage 2 as built: double Esc cancels a quick take (2026-12-03)
Joel approved it on 2026-12-03 ("lets do it all", typed in the lead's session). That reverses `f4ef08f` for quick takes only: ordinary display takes still leave Esc to the app being shown.
- **What Joel sees:** a quick take holds Esc while it records, and while its after-stop step ("Transcribing…") runs. The first press shows `esc again to cancel` on the pill for 1.5 s. A second press within that window cancels the take.
- **What a cancel does:**
  - The recorder stops normally, so the file is saved by its own partial-then-rename contract.
  - The app moves the file to the Trash (`SessionEffects.trash`, inert unless `.live` is installed, so a probe never touches the real Trash).
  - No after-stop output, no clipboard write, no sound, no recents entry.
  - During Transcribing, `AfterStopRunner.cancel()` SIGTERMs the command's pid. Its completion then trashes the file instead of copying.
  - Before capture (`.starting`) a double press is the ordinary countdown cancel: SIGUSR2, nothing written.
  - The log says `cancel requested (esc twice)` and then `cancelled; moved … to the Trash`, or `could not move … left in place`.
- **Recents:** a quick take now enters recents when its after-stop step ends, not at save. A quit during Transcribing leaves that take out of recents, though its file stays on disk.
  Superseded 2026-12-24 (DIG-3079): quick takes never enter recents. They were filling its five places, then going missing when retention deleted their videos. The list also drops, at launch, any a build before this one put there, by their path (`QuickRecordSettings.namesQuickTake`): `<quick-take home>/<day>/…<day>-<HHmmss>.mp4`. A take saved to a folder set in `quick-record.json` can't be told apart that way, so an old entry for one stays until newer recordings push it out.
- **Code:**
  - `SessionController`: `quickEscapeTake`, `quickEscape`, `cancelQuick`, `trashCancelled` and `releaseQuickEscape`. Every exit path releases Esc; `beginCountdown` releases any held Esc before it claims for the new take.
  - `PillController.escapeArmed` and `PillView` (`escapeArmed`).
  - `AfterStopRunner.cancel`.
  - The pill doesn't show the esc hint on quick takes until the first press, which keeps the approved look.
- **Probe:** `b/esc-case.swift`, with stub `HotkeyManager.held`. Its checks:
  - Esc is held, and one press only arms the cancel.
  - A double press while recording saves, then trashes, with no clipboard, sound or recents, and Esc released.
  - Presses 1.7 s apart don't cancel.
  - A double press during a slow after-stop command ends it with nothing copied.
  - An ordinary display take doesn't hold Esc.
- **Only the test drive proves:**
  - A real Esc press reaching the app through Carbon, and that the Esc no longer reaches the app on screen (Claude Code included).
  - The file landing in his real Trash.
  - That `feedbacknotes transcript`'s own children die with it. SIGTERM goes only to the pid the runner spawned. In the probe the command `exec`s, so that pid is the one doing the work.
- Recorder contract added in stage 3 (handshake stdout only, from warm-up on): `windowclip:mic open <name>`, `mic none <reason>`, `mic lost <reason>`, `level <dBFS>` (about 12 a second), `mic silent` (below -80 dBFS for 3 s of audio) and `mic sound`. Joel's take 5 on 2026-12-02 measured a floor of about -66 dBFS between words and -44 to -36 dBFS for speech (0.5 s RMS windows), so -80 means a dead input, not a quiet room. The mini has no built-in mic; its inputs are `USB MIC/INPUT Adapter` (the default on 2026-12-02), `Shure MV7` and `MOTIV Mix Virtual`.
- Stage 3 proof: the recorder suite on synthetic audio. Not proven: real mic buffers (whose format is logged as `recorder: mic format …` on the first buffer) and `mic lost` (the device-disconnect and session-error observers). Both wait for the test drive. Commit `51c3ee4`.

### Stage 4 as built (2026-12-03)
Joel approved the calmer look on 2026-12-02 ("ya looks good"), after asking for less colour in the first round.
- **Look:** red dot · clock | 15 level bars | Stop. Since 2026-12-07 (Joel's pill review) there is no mic icon. Since 2026-12-16 (Joel asked for "just the first few characters" of the mic) a 34 pt slot after the clock shows the mic's label from `mics.json`, or its device name cut short, from "Starting…" on (README › Which mic); the full name is its tooltip. The bars are the last ~1.2 s of `level` lines, newest on the right, scaled -62..-30 dBFS (`PillMic.floorDBFS`/`ceilingDBFS`), so his room (-66) reads as a row of dots. It is not VoiceInk's animated sine wave: it can't move unless sound arrives. In a warning, the word takes the bars' place: "No sound" in amber for `mic silent`, "No mic" or "Mic lost" in red. Only the word is coloured, and the raw reason goes only to the tooltip and the log. After one Esc, `esc` "cancel" takes the bars' place for 1.5 s. Every part has a fixed width, so the capsule keeps one width for the whole take. After Stop the filename is cut to 170 pt and fades out at its right edge; an armed Esc hint sits over that edge. "Copied path only" shows a grey mark and amber words instead of the green check. The panel is darkAqua, so the spinner draws light on the black pill in Light mode.
- **Code:**
  - `PillMic.swift`: `MicEvent(lifecycle:)` parses the lines, and `PillMic` is the `@Observable` per-take model (no SwiftUI, so the session probe compiles it).
  - `MicSegment.swift`: the view.
  - `Recorder.onMic`: its `handleLifecycle` default branch feeds it. It is reset in `cancel()` and `finishBeforeExit`.
  - `SessionController.beginCountdown`: `pill.mic = request.quick ? PillMic() : nil`, and `recorder.onMic` is pointed at that take's model, weakly.
  - `PillController.mic` is passed into `rootView`. Levels redraw only `MicSegment` through observation, never through `update`/`layout`.
  - The segment shows only in `.recording`. During `.starting` the mic lines already land in the model.
- **Design surface:** `app/tools/pill-render/run.sh <out-dir>` (CLAUDE.md, Debug). Renders: `~/Scratch/windowclip/2026-12-02-pill-meter/`.
- **Probe:**
  - `b/mic-case.swift` drives a stand-in recorder that prints `STANDIN_MIC` lines. It checks that a quick take shows the device, level and silence; that an ordinary take after it shows no meter though its recorder prints mic lines; and that the next quick take gets a fresh model (`mic none`, no name or levels carried over).
  - Old trees use `b/mic-case-none.swift`.
  - `mic-pill-stub.swift` and `a/mic-recorder-stub.swift` add the new properties to the stubs, with static storage (an extension can't hold a stored property). They are included only when the tree has `PillMic.swift`.
- **Left for the test drive:** real mic buffers driving the bars; `mic lost` from a real unplug; whether the bars feel right at ~12 lines a second with the 80 ms animation; the pill's absence from the file; and the device name his real inputs report.

### Stage 4 handover: the pill meter (quick takes only)
What to show: the level, as a row of dots or bars like VoiceInk's (`~/Code/voiceink-src/VoiceInk/Features/Recording/Components/AudioVisualizerView.swift`: 15 bars, an EMA of 0.6/0.4, -60..0 dB). Scale ours to about -65..-25 dBFS, because Joel's speech peaks near -36. Show the device name exactly as `mic open` gives it. Flag `mic silent` in amber; flag `mic none` and `mic lost` in red. Never flag a quiet room.
- **Where stdout is parsed:** `app/Sources/Recorder.swift`. `readLifecycle` keeps only lines that start with `windowclip:` and hands each to `handleLifecycle` on the main actor, which today knows `armed` and `capturing` and ignores the rest (`default: break`). Add `level`, `mic open|none|lost|silent|sound` there, as new callbacks beside `onArmed`.
- **Reset every new callback in `Recorder.cancel()` and `finishBeforeExit`, as `onArmed` is,** and keep the mic state per take. The ⌥⌘R pill must never inherit a quick take's meter. That kind of leak is the DIG-2652 history (two days of takes sent to the wrong place).
- **Gate it to quick takes:** ⌥⌘R takes get the same recorder lines (the app always sets `RECORDER_HANDSHAKE`), so the gate goes in `SessionController`. Use `request.quick`, which is assigned whole in `beginCountdown` and cleared in `clearRequest()`. The pill is driven from `startTake` (`pill.update(.recording(elapsed: 0))`) and `tickElapsed` (every 0.5 s). Quick takes show `.starting` first (`beginCountdown`, the `request.quick` branch).
- **The pill:** `PillState` and `PillView` (`app/Sources/PillView.swift`; the `.recording` case is where the meter goes), and `PillController.show`/`update` (`app/Sources/PillController.swift`). `update` rebuilds the whole `rootView` and re-runs `layout` (fittingSize) on every call. Don't push about 12 level updates a second through it: give the meter its own observable model, give it a fixed width so the capsule doesn't twitch, and keep `PillState` equality off the level. `layout` uses `panel.screen ?? NSScreen.main`. That's fine on the mini's single display, but a quick take should pin the pill to the recorded display.
- **The session probe stubs both types** (`test/session-probe/stubs.swift`: `PillState.name`, `PillController.states`). A changed `.recording` signature, or a new state, needs the stub changed too. The stand-in recorder (`test/session-probe/stand-in-recorder-new.sh`) can print the new lines to drive the parsing and the reset-per-take cases. Show the cases red on a mutant first (see `CLAUDE.md`: the probe must still fail on `3fe3170`).
- **The pill stays out of the file because of** `RECORDER_EXCLUDE_PID`, an application-level SCK exclusion (`cmd/recorder/FrameSource.swift`, display filter). Draw the meter inside the existing pill panel, so it is the same window and no new window is created. Whether it's really absent from the file gets checked at the test drive, not on Joel's old takes (lead's ruling).
- **Design surface, still open (the lead decides, and Joel's eye judges):** (a) extend `mockups/hotkey-ui/components/pill.tsx`. That's the runtime route `stage-hotkey-ui` where Joel signed off the pill (project-lead memory), but it has to be translated to SwiftUI afterwards. Or (b) build a throwaway offscreen `ImageRenderer` harness that renders the real `PillView` states (with `freezeAnimation`) to PNGs, with no window. It shows the true pixels, but it's a new instrument, so say so in the report. Showing a window, or `--debug-show`, needs Joel's go.
- **Dev identity:** `RECORDER_NO_AUDIO` is set there, so its pill would honestly say no mic (`mic none RECORDER_NO_AUDIO`).
- **Timing:** the full `bun run test` takes about 200 s on the mini, so run it in the background. Build with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`. Never filter a build's output with only `grep error:`, which hides a missing tool: check `git status` or the binary's mtime afterwards.

## What it is for
Joel talks over his screen and points; an agent reads the video with `feedbacknotes`.
Sending video feedback should cost no more than dictating: ⌘⇧; starts, ⌘⇧; stops, paste.

## Rulings (lead, 2026-11-30)
- ⌘⇧; starts a whole-display take at once: no picker, no countdown, screen under the cursor, cursor + mic. Same key stops. ⌥⌘R unchanged (and also stops a quick take).
- After-stop command runs ONLY for ⌘⇧; takes. App runs `<command> <video path>` via `$SHELL -l -c`, copies stdout exactly as printed, writes the clipboard once. Command fails / prints nothing → path + one reason line.
- Settings: JSON file + CLI setter. Quick record ships OFF by default.
- Joel's config: folder `~/Scratch/feedback-video/recordings/`, prefix `feedback-`, command `feedbacknotes transcript` (being built in ~/Code/video by its owner; don't edit it).
- Start sound when capture actually begins. One sound when the clipboard is ready. No cancel on quick takes.
  Superseded 2026-12-05 (Joel: "turn off the sound effect now that we have a good visual"): no start or ready
  sound, the pill shows both; a failed after-stop command still beeps, as do the session's errors.
- VoiceInk stores ⌘⇧; for its disabled Rewrite mode: leave it; tested at Joel's test drive.
- Joel's approvals for stage 3 (typed in the lead's session): short test takes of his whole screen + mic through the app's own control path (no real keypresses), files to ~/Scratch, deleted once checked; install over /Applications/Windowclip.app with the old app kept as a backup, relaunch, one ordinary take afterwards. Restarting is OK.

## Traps found on the mini (2026-11-30)
- `xcode-select -p` is CommandLineTools there. Plain `swiftc` (what `build.sh` and the probes call) can't
  find the SwiftUI macro plugin: `PillView.swift` fails with "SwiftUIMacros.StateMacro could not be found".
  Prefix every build and probe with `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer`
  (no sudo, nothing global changed).

## What stage 2 built
- `app/Sources/QuickRecord.swift`: `QuickRecordSettings` (`quick-record.json` in AppSupport: enabled, folder, prefix,
  command), `recordingURL`, `SessionEffects` (clipboard + sounds; inert by default, `.live` installed by the app),
  `AfterStopRunner` (`$SHELL -l -c '<command> "$1"' windowclip-after-stop <video>`; env WINDOWCLIP_VIDEO,
  WINDOWCLIP_DURATION; 300 s timeout → SIGTERM to its own pid; stdout copied as printed; fallback = path + reason line).
- `SessionController.quickToggle()`: idle/saved/picking → quick take; countdown → cancel; recording → stop.
  `SessionRequest.quick` + `afterStopCommand` (read when the take starts). Quick path in `beginCountdown`: pill
  `.starting`, prepare, `beginRecording()` at once (go-before-armed path). No start sound (2026-12-05).
  `recorderExited` reads quick/command before `clearRequest()`, then `finishQuick`: pill `.finishing(…Transcribing…)`,
  runner, ONE `effects.copy`, a beep only on failure, pill "Copied"/"Copied path only" only if the take still owns the pill.
  `TakePlan.Origin.quick` → log says `output=… (from: quick)`. state.json: `request.quick`, `quickRecord`, `afterStopRunning`.
- `HotkeyManager.Binding.quick` (⌘⇧;, kVK_ANSI_Semicolon), registered at launch only if enabled and the identity
  registers hotkeys. `DevCommands` `quick` (dev only). Prod socket answers `quick` ONLY when launched with
  `--quick-socket` (stage 3's no-keypress path). `PillController.show` invalidates a running fade.
- `DisplayEnumerator.underPointer()`.

- `windowclip [--dev] quick [--on|--off] [--folder] [--prefix] [--command|--no-command] [--root <dir>]` (src/cli.ts
  `runQuick`), twin of `QuickRecordSettings`. The app reads `enabled` at launch (hotkey registration) and the rest
  at every ⌘⇧; press.
- Probe: `test/session-probe/quick-support.swift`, `a/quick-case.swift`, `b/quick-case.swift` (+ `-none` twins for
  old trees), `STANDIN_ARM_DELAY` in the stand-in recorder, stub `PillState.name`/`PillController.states`,
  stub recorder creates a missing output file. `run.sh` includes them when the tree has `QuickRecord.swift`.

## Command contract (as built)
`$SHELL -l -c '<command> "$1"' windowclip-after-stop <video>` — so `<command>` is a prefix the path is appended to
(`sh -c '…; exit 3'` works; a bare `exit 3` would get the path as an extra argument). Non-POSIX `$SHELL` (fish…) →
`/bin/zsh`. stdin /dev/null. stdout copied as printed, minus trailing newlines (lead's ruling, stage 3: a pasted
trailing newline would run the line in a plain shell).
A grandchild that keeps stdout open past the timeout would hold the reader; SIGTERM goes only to the pid we spawned.

**Delivered elsewhere (2026-12-05).** Each run also gets `WINDOWCLIP_RESULT`, the path of an empty 0600 file the app
makes in its temp folder and removes after the command exits. The command may write one JSON object there:
`{"delivered": "<name>"}` says it already delivered the text itself, so the app copies stdout as usual but never
pastes (log: `not pasted: the after-stop command delivered it to <name>`; no Accessibility ask; pill
`Sent to <name>`, or plain `Sent` for a name over 12 characters; the copy-editor's wording). Honoured only with exit
0 and non-empty stdout; a failed command still falls back and beeps, and the log keeps its claim. `{"note": "…"}`
goes to the log on the `after-stop: … exit` line and changes nothing. Empty, unreadable or over 64 KB: today's
behaviour, the problem logged. The variable doubles as a handshake: a command can tell it runs under an app that
won't paste a delivered take. The name is a short noun ("Assistant"), shown as sent, never cased by the app. A
double-Esc after delivery still trashes the take and logs `cancelled after the after-stop command delivered it`.
Probe: `a/paste-case.swift` (`reportingCommand` in `quick-support.swift`); `test/paste-suite` has the rule's row.

## Stage 3 plan: prove a quick take on the prod build with no keypress
1. Build Developer ID prod on the mini: `DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer ./app/build.sh`
   (identity now present on the mini; signing may prompt). Check plist sha, recorder minos.
2. Back up: `ditto /Applications/Windowclip.app ~/Scratch/windowclip/2026-11-30-backup/Windowclip.app` + `KEEP`.
3. Quit his app (approved), install the new bundle, `rm -rf app/build`.
4. Joel's config with THIS branch's CLI (his daily CLI in ~/Code/windowclip has no `quick`):
   `bun run src/cli.ts quick --on --folder ~/Scratch/feedback-video/recordings --prefix feedback- --command 'feedbacknotes transcript'`
   (if the `transcript` mode isn't ready, start with no command; the path path is still proven).
5. `open -a /Applications/Windowclip.app --args --quick-socket`. Log must show `registered ⌘⇧;` and `--quick-socket`.
6. Send `{"command":"quick"}` on the socket (approved control path), talk ~10 s, send it again. Prove from the log:
   `display=3 … output=…/recordings/feedback-… (from: quick) background=none`, warming→armed→go with no countdown,
   saved, `after-stop: pid … exit 0`, `clipboard ← ok`. Compare `pbpaste` with a second
   `feedbacknotes transcript <file>` run. Sample `ps -o %cpu,rss -p <recorder pid>` during the take.
   Watch for any TCC prompt from the after-stop child.
7. Delete the test takes (only files this stage made), relaunch WITHOUT `--quick-socket`, then one ordinary take
   through the socket `start` with no output: log must say Desktop `(from: default)`; delete that file.
8. The ⌘⇧; press itself (and whether VoiceInk's stored Rewrite binding interferes) waits for Joel's test drive;
   the `registered ⌘⇧;` log line only proves the Carbon registration succeeded.

## Stage log
- Stage 1 (plan): reported 2026-11-30.
- Stage 2 (build + probes), 2026-11-30, committed on `feat/record-hotkey`. Proof rungs: compile (Xcode toolchain,
  `swiftc -target arm64-apple-macosx15.0 app/Sources/*.swift`, never run); session probe before (base `38f758c`:
  A 20 + B 5 pass) and after (A 33 + B 8 pass); positive controls: `3fe3170` still fails (A 5, B 3), and a mutant
  that reads `request.quick` after `clearRequest()` fails 10 quick checks; full `bun run test` green (session,
  recorder, identity, doctor). CLI `quick` exercised against a `--root` scratch dir only. Nothing ran against the
  installed app, its socket or its support folder. Not proven: the pill's new states rendering (no window was shown),
  the real after-stop shell under launchd's environment, ⌘⇧; reaching the app.
- Stage 3 (install + real takes): next, plan above.
- Stage 4 (smaller quick takes), 2026-12-01. Joel's 12:40 take was 3840x2160 at ~18 Mbps, 1.7 GB. Now
  `quick-record.json` `maxSide` (default 1920 when the key is absent; `0`/`null`/`"full"` = full size;
  CLI `quick --max-side <px|full>`) → `SessionRequest.maxSide` → `Recorder.prepare(maxSide:)` →
  env `RECORDER_MAX_SIDE` (set or REMOVED for every take, so an inherited value can't reach an ordinary take)
  → `displayOutputSize(maxSide:)`. The capped size is what SCK is asked for (`config.width/height`), so
  capture is cheaper too, and `displayBitrate` scales per pixel (40 Mbps cap → 12 Mbps target at 1080p).
  Read at every ⌘⇧; press. Window takes ignore it (fixed 1920x1080). Proof: recorder suite size math +
  a synthetic 3840x2160 display take with and without the env; session probe A (maxSide passed for quick,
  nil for the next ⌥⌘R take, settings parsing) and B (real Recorder.swift: stand-in sees 1920 for quick,
  `none` for an ordinary take even with RECORDER_MAX_SIDE in the app's own env).

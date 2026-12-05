# Quick-take events sidecar: plan, rulings and stage log

Branch `feat/quick-take-events`, worktree `~/Code/stage-studio-quick-events`, off `feat/quick-cancel-hud` (`63dd842`).
A fresh engineer starts here plus the code. Read `CLAUDE.md` and `QUICK-RECORD.md` first.

## What it is for
An agent answering a ⌘⇧; quick take spends 10–15 s working out where Joel pointed; the reader
(`feedbacknotes`, ~/Code/video/rig/feedbacknotes) guesses the cursor from pixels, slowly, and invents
gestures on playing video. Exact cursor and click data from the app fixes both. The app records raw
facts; feedbacknotes names gestures. Ordinary (non-quick) takes are unchanged.

## The contract
Windowclip events v1, drafted 2026-11-28: `docs/windowclip-events.schema.json` in this repo is now the
canonical copy (the draft in ~/Code/video/rig is the reader's copy). feedbacknotes `find_sidecar` /
`load_sidecar` (feedbacknotes.py ~533) read `<stem>.events.jsonl`: header with `schema`,
`version: 1`, `coords: "video"`, `video.width`; `move` (t, x, y, in); `down`/`up`/`scroll`; `end`.
We write a subset: header, move, down, up, scroll, end. No keys of any kind (PA's ruling).

## Rulings (lead, 2026-12-04)
1. No permission probe. Cursor position is polled in the recorder (no TCC service covers it).
   Clicks and scroll come from the app's `NSEvent.addGlobalMonitorForEvents` (docs: only key events
   need Accessibility) and are forwarded to the recorder. Prove the clocks line up. If the monitor turns
   out to need a grant: stop and report, no workaround.
2. Drop downs/ups over our own pill; keep moves. (A global monitor never sees events sent to its own
   app, so the pill's clicks are dropped by construction; the test drive confirms.)
3. Scroll: counts only, from the global monitor; `capabilities.scroll = "count"`.
4. (Next stage) a bad hand-edited shortcut logs, registers the default, says so in state.
5. `"events"` in quick-record.json, default on.
Constraints: never drive Joel's app or socket; nothing on screen without asking; public repo;
pathspec commits; nothing pushed or installed; runs past ~6 min go back to the lead as a command.

## Design
- **App** (`SessionController` → `Recorder.prepare(…, events:)`): `RECORDER_EVENTS=1` for quick takes
  when `quick-record.json` `events` is not false; removed for every other take (DIG-2652 shape).
  With it, the recorder's stdin is a pipe and `EventForwarder` (global monitor for mouse down/up and
  scroll) writes one line per event: `down <ts> <x> <y> <button> <n>`, `up <ts> <x> <y> <button>`,
  `scroll <ts> <x> <y>`. `ts` is `NSEvent.timestamp` (seconds since boot, host clock), x/y are global
  points, top-left origin (`event.cgEvent.location`). The write end ignores SIGPIPE.
- **Recorder** (`cmd/recorder/Events.swift`), display targets only:
  - polls `CGEvent(source: nil).location` at 60 Hz, stamps each sample with the host clock;
  - reads stdin lines on its own thread;
  - `t = host seconds − first written frame's PTS`; the last pre-start sample is written as t=0;
    records before t=0 or after the last frame are dropped;
  - video px = (point − display origin) × (outW / bounds.w, outH / bounds.h); `in` = inside bounds;
  - scroll events become bursts (a gap over 0.25 s ends one), count only;
  - writes `.<stem>.partial-<pid>.events.jsonl`, renamed to `<stem>.events.jsonl` after the mp4's
    rename; removed on discard, exit 3 or error. A sidecar failure never fails the take.
- **Test seam:** `RECORDER_POINTER_SOURCE=synthetic:<W>x<H>` declares a display of W×H points and
  plays a scripted path in place of the real pointer; the synthetic frame source draws a block where
  the path is, so frames and sidecar can be compared.

## Proof plan
- `test/mutant.sh <run.sh> <file> <find> <replace>`: must-fail controls (built first).
- Recorder suite: non-1:1 display (1512×982 pt → 1920×1246), block-vs-sidecar alignment; stdin clicks
  (double, drag, scroll burst, a back-dated ts); lifecycle (SIGUSR2, exit 3, parent death, no env, window
  target); NSEvent timestamp vs host clock.
- Mutants: backing scale instead of points-to-video; t0 from process start; receipt-time stamping;
  sidecar rename skipped.
- Session probe: quick take gets `RECORDER_EVENTS`, the ordinary take after it doesn't (even with it in
  the app's env); `events: false`; a cancel trashes the sidecar too.
- Oracle (one-off, not in the suite): feedbacknotes' own `load_sidecar` on a suite sidecar.
- CPU: the poller on a synthetic take with and without `RECORDER_EVENTS`.
- Test drive only: real clicks arriving through the global monitor, the pill click absent, latency vs
  frames on real SCK.

## Stage log
- Stage 1 (plan): reported 2026-12-04.
- Stage 2 (build), 2026-12-04:
  - [x] `test/mutant.sh` (bites on the Finalize rename mutant; passes-through a log-string mutant as
        DOES NOT BITE; refuses a find that isn't unique)
  - [x] Clock check (scratch probe, not committed): a global monitor for mouse-moved in a no-window
        process from my cmux shell saw 2267 of Joel's real moves in 90 s; delivery host time minus
        `NSEvent.timestamp` was min 0.39, median 0.54, p95 5.41, max 9.22 ms, never negative. So
        `NSEvent.timestamp` is the host clock SCK stamps frames on. (cmux holds Accessibility, so this
        says nothing about whether the monitor needs a grant; the test drive does.) A constructed
        `CGEvent(source: nil)` has timestamp 0, so it can't stand in for a real event.
  - [x] App: `events` in quick-record.json → `SessionRequest.events` → `Recorder.prepare(events:)` sets or
        removes `RECORDER_EVENTS`, pipes stdin to `EventForwarder`; a cancel trashes the sidecar too.

  - [x] Recorder: `cmd/recorder/Events.swift` (EventLog, PointerGeometry, synthetic pointer seam), hooks in
        `Writer.swift` (session start, each appended frame), marker square in `SyntheticSource`, wiring in
        `main.swift` (`makeEventLog`, `finish` after the mp4's rename). Records are kept in memory and written
        once (hidden, then renamed), so nothing is on disk for a discarded or failed take. Drag = the button
        came up more than 4 points from where it went down (from the click events' own points; the polled
        path is a different source and made every press read as a drag in the first run).
  - [x] Recorder suite `test/recorder-suite/events.swift` (runs when the tree has Events.swift): header,
        end, moves from t=0, square-vs-sidecar within 12 px (measured worst 1.3 px over six frame times),
        exact mapping of a click, back-dated click placed at its own time (±2 ms), double click n=2, one
        drag, scroll bursts n=1 and n=8; lifecycle: no env, window target, SIGUSR2, exit 3, warm-up clicks,
        parent SIGKILL.
  - [x] Oracle: feedbacknotes' own `find_sidecar`/`load_sidecar`/`describe_events` (run under uv, read-only,
        scratch script) read a synthetic sidecar with no note, `source: sidecar …`, and printed the click,
        drag and scroll lines. Script: scratch `oracle/oracle.py`; feeder `feed.py` stamps lines with
        `time.clock_gettime(CLOCK_UPTIME_RAW)`, which is the host clock.
  - [x] CLI `quick --events | --no-events` (twin default true); `docs/windowclip-events.schema.json` is the
        canonical schema (wording updated for what ships, no personal names).
  - [x] Recorder mutants, all bite (each `test/mutant.sh test/recorder-suite/run.sh cmd/recorder/Events.swift …`):
        mapping (`* Double(videoW) / bounds.width,` → `* scale,`: worst 759 px, click at x 200 not 127);
        t0 (`self.t0 = pts` → `self.t0 = syntheticEpoch`: worst 72.8 px); receipt time (`let t = ts - t0` →
        `received - t0`); rename skipped (`guard rename(partial, final) == 0` → `guard true`); before-t0 guard
        removed (one late back-dated click written).
        Two of these first DID NOT BITE, and both were fixed in the test or the seam, not by loosening:
        `syntheticEpoch` was a lazy global in Events.swift, so it was first read at the first frame and a
        t0-from-process-start bug was invisible; it now lives in main.swift, set at launch. The warm-up
        click case only sent clicks before t0 existed; it now also sends a back-dated click after go.
  - [x] Session probe green with `b/events-case.swift` (only for trees with EventForwarder.swift; old trees get
        `events-case-none.swift`): quick take → `events=1 stdin=pipe` + sidecar; next ordinary take
        `events=none` though the probe's own env has RECORDER_EVENTS=1; `"events": false` → none; double-Esc
        cancel trashes video and sidecar; settings parsing; the forwarder's exact lines and no key line.
        The stand-in recorder records `events=` and `stdin=` and writes a sidecar on TERM when asked.
        `quick-case`/`esc-case` now count only `.mp4` files (a sidecar would have broken their counts).
  - [x] Session mutants, all bite (`test/mutant.sh test/session-probe/run.sh …`): Recorder.swift
        `env["RECORDER_EVENTS"] = events ? "1" : nil` → `… : env["RECORDER_EVENTS"]` (the ordinary take and
        the events-off take get `events=1`); SessionController `if FileManager.default.fileExists(atPath:
        sidecar.path) {` → `if false {` (only the mp4 trashed); QuickRecord `settings.events = json["events"]
        as? Bool ?? true` → `= true` (parsing reads [true, true, true, true]).
  - [x] CPU: a 22 s synthetic 1920x1080 display take, CPU time between 4 s and 19 s: 0.93 s without
        RECORDER_EVENTS, 0.97 s with the real pointer poller (about 0.2% of a core, inside run-to-run noise).
        The real poller read a position from my shell (1 move: the cursor didn't move); that sidecar was
        deleted with its take.
  - [x] Commits: `7dd51f3` mutant runner, `cee52b5` recorder side + suite + schema, `d659841` app, CLI,
        README, probe.

## What only the test drive proves (Joel's go, through the lead)
- That the global monitor needs no grant in the installed app (the clock probe ran under cmux, which holds
  Accessibility). If a prompt appears or clicks never arrive: stop and report, per ruling 1. The recorder's
  `events:` log line counts downs and scroll bursts and prints the input lag; a lag far outside 0–50 ms, or
  `CLOCK MISMATCH`, means the clocks disagree in the real app.
- That a click on the pill is absent from the sidecar (documented AppKit behaviour, untested here).
- Cursor-vs-frame latency on real ScreenCaptureKit frames (the synthetic seam has no capture latency):
  compare `feedbacknotes frame <video> <t> --cursor` against the sidecar's position at t on a few moves.
- The sidecar reaching `feedbacknotes` on a real take (the after-stop command runs after the rename).

## Stage 3: the configurable shortcut (built 2026-12-04)
- `app/Sources/QuickShortcut.swift`: `QuickShortcut.parse` (modifiers cmd/command, ctrl/control, opt/option/alt,
  shift, then one key: a-z, 0-9, `; ' , . / [ ] \ - =` and the backtick, space, f1-f20, physical US positions). Refused: no
  cmd/ctrl/opt, esc, cmd+opt+r (the picker), unknown keys or modifiers, a repeated modifier, a bad shape.
  Canonical text orders cmd, ctrl, opt, shift. `clashes(with:)` against `CopySymbolicHotKeys` (measured: Carbon
  flags, Spotlight's cmd+space reads 256; other bits masked off). `quickHotkeyReport` makes the launch log lines
  and the state string.
- `QuickRecordSettings.shortcut` / `shortcutProblem` (a hand-edited value that won't parse → the default plus a
  problem line); `payload` carries both, so `state.json`'s `quickRecord` and the doctor show them.
- `HotkeyManager.quickShortcut` overrides `.quick`'s keys; `lastStatus` keeps the OSStatus. `AppDelegate` logs the
  report and publishes `quickHotkey` as `registered <keys>` / `failed <keys> (OSStatus n)` with `(the file's
  shortcut was not understood)` / `(also a system shortcut)` appended. `Doctor.swift` passes `quickHotkey`
  through and reads `quickRecord` from the file in both modes; the CLI's `--files` doctor does the same with
  the TS parser.
- CLI `quick --shortcut <keys>`: `src/shortcut.ts` (twin parser, same messages); refuses with exit 64.
- Proof: `test/shortcut-suite` (in `test/run.sh`): both parsers on one 20-case table (`cases.json`), key codes,
  the clash mask, the three report shapes. Doctor suite: bad shortcut → default + reason (app and CLI), good
  shortcut read as written, live `quickHotkey` passed through. Mutants, all bite: Swift and TS modifier
  refusal removed; settings ignoring the file; the problem dropped from the payload; Doctor not passing
  `quickHotkey`.
- Not proven (compile only): `HotkeyManager` registering the configured keys and `AppDelegate`'s glue. Testing
  them would grab a real global hotkey on Joel's machine (the dev identity registers none). The test drive:
  set `--shortcut cmd+;` with VoiceInk moved off ⌘; first, relaunch, check the log says `registered cmd+;`
  and a press starts a take. VoiceInk's head-insert session event tap can swallow ⌘; while our registration
  still succeeds.

## Stage 4: a repeated press, and no quick-take sounds (2026-12-05)
- Joel's first take on the installed build had its first press twice: two byte-identical `down` records,
  "6 downs" for 5 presses. The unified log shows WindowServer handled one button-down; the app had one
  forwarder (one `recorder warming` line, take 1 of its process), and the recorder's stdin splitter was
  checked against 20,001 random chunkings with no repeats. So the global monitor wrote one press twice,
  and the recorder kept both. Why AppKit delivered it twice is not known: 9 presses into fresh windowless
  monitor processes (3 of them first clicks) never repeated. The pill on screen, an app idle 93 min and a
  live capture were all absent from that probe.
- Fix, in the recorder only: `EventLog.ingest` drops a line whose timestamp field equals the last kept one
  for its `down <button>`, `up <button>` or `scroll`, and the summary says `N repeated input lines dropped`.
  Two real presses never share a microsecond timestamp. Not keyed on "button already down": an up that went
  to our own pill is never seen, so that rule would drop the next real press.
- Proof: the recorder suite sends one press whose down line arrives twice and one scroll line twice. On the
  old recorder: 3 FAIL (2 downs at the press, a burst of 9, "7 downs"). Mutant `if lastStamp[key] == f[1] {`
  → `if false {` bites. The scroll-burst duration check now compares against the stamps actually sent: the
  fixed 0.14 ± 0.06 s sat at its edge (0.186–0.202 s measured).
- Not done, kept for next time: a debug option that writes the raw stdin lines beside the sidecar, so the
  next repeat shows when each copy arrived; and a second guard in `EventForwarder` on the mouse event
  number (unique per press, shared by its down and up), which the session probe can't yet reach.
- Sounds (Joel: "turn off the sound effect now that we have a good visual"): no Tink at start, no Pop when
  the clipboard is ready. `SessionEffects.Sound` has only `.failed`: a failed after-stop command beeps, and
  every `NSSound.beep()` in `SessionController` stays. Session probes now expect no sound on a good take.

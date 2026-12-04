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

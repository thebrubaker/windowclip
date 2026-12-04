---
name: tests-that-pass-on-broken-code
description: Recorder suite cases that went green on unfixed code in stage C (parent death, writer failure) and why; how to make a process-death or failure test faithful before trusting its green
metadata:
  type: feedback
---

A new failure case has to be seen red on unfixed code before its green means anything. Twice in stage C (2026-11-13) a case passed on broken code:

- **Parent death.** The recorder's stdout and stderr go to pipes whose reader is its parent. When the parent dies, the reader goes too, and the next diagnostic write killed the recorder by SIGPIPE before it renamed the take.
  - First version: SIGKILL the bash parent, then close the suite's own `Pipe` read handles. Green on broken code. Closing a Foundation read handle that has a `readabilityHandler` did not remove the last reader, as far as I could tell.
  - Second version: a FIFO read by `cat`, parent killed first, then `cat`. Still green. The parent watch wrote its stop line while `cat` still read, and the next write came only after the rename.
  - Faithful: kill the reader first, then the parent, 0.2 s apart. Red: a partial left behind. The SIGPIPE fix then made it green.
- **Writer failure.** An output path in a missing directory fails at `AVAssetWriter` init (exit 1), so "stops once with exit 1" passed without ever reaching `startWriting`. A read-only directory does reach it.

**Why:** a confident green on the paths that lose Joel's takes is the worst outcome this program exists to prevent. A shell probe (`recorder … 2>&1 | (sleep 2)`, then SIGTERM) found the SIGPIPE bug that the first suite case missed.

**How to apply:** for any death, signal or failure case, first prove the mechanism by hand on the unfixed binary: who reads, who dies, in what order. Then make the suite case reproduce that order and watch it go red. If it can't go red, the case isn't testing the bug. Don't pipe a shell probe to an open-ended recorder that you then `wait` on: with no cap, it never ends.

**Added 2026-12-04 (events sidecar):** two of five recorder mutants first passed. The t0 one passed because a lazy global made the seam's "process start" equal the first frame; the warm-up one because the case only sent clicks before t0 existed, never a back-dated click arriving after it. Both were fixed in the test or the seam, never by loosening a tolerance. Also: on Joel's 1:1 display (one point = one video pixel) a points/pixels mix-up can't fail, so geometry tests use a display that isn't 1:1. `test/mutant.sh <run.sh> <file> <find> <replace>` now makes each control one line.

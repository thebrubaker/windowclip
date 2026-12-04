---
name: macos-verification-traps
description: Traps hit proving Windowclip work — lazy Swift globals hid a timing bug, real vs constructed event timestamps, suites past the 180 s cap, copied platform binaries die, Spotlight misses worktree bundles, swiftc "error" noise, a grep filter hiding a missing tool, AVAssetReader audio hanging, EOF readabilityHandlers spinning, proving "nothing changed"
metadata:
  type: reference
---

**Added 2026-12-04 (events sidecar):**
- **Swift globals outside `main.swift` are lazy.** A `let epoch = hostSeconds()` in Events.swift was first read at the first frame, not at launch, so a "t0 from process start" mutant changed nothing and the alignment test passed on it. Anything a seam or a test treats as "process start" goes in `main.swift`, whose globals run in order at launch.
- **Real `NSEvent.timestamp` is the host clock** (the clock SCK stamps frames on): a passive global monitor saw real mouse moves delivered 0.39–9.2 ms after their stamp, never before. But **a constructed `CGEvent(source: nil)` has timestamp 0**, so it can't stand in for a real event in a clock check. `ProcessInfo.systemUptime`, `CMClockGetHostTimeClock` and Python's `time.clock_gettime(CLOCK_UPTIME_RAW)` agree to microseconds.
- **The session probe now runs ~222 s and the full suite past the Bash tool's 180 s foreground cap.** Launch them with `run_in_background` and wait for the completion notice. A foreground `until grep …; do sleep; done` gets moved to the background at 175 s anyway and costs a round trip each time.

**Added 2026-12-03 (quick HUD stages 4b and 2):**
- **SIGTERM to `sh -c 'sleep 30'` kills the shell but not the sleep.** The orphaned sleep keeps the stdout pipe open, so `AfterStopRunner`'s `readDataToEndOfFile` waits for it anyway. A probe's slow after-stop command must `exec` its worker, so the pid that gets SIGTERM is the one holding the pipe. The real `feedbacknotes` may have its own children. That is why "cancel during Transcribing ends promptly" is a test-drive claim, not a probe claim.
- **Probe stubs are shared with old trees** (`3fe3170`, base commits), so a stub can't name a type the old trees lack. Add the new property from a separate file, included only when the tree has the new source, as an extension backed by `static` storage (an extension can't hold a stored property). That's how `mic-pill-stub.swift` works.
- **A mutant shows which check catches what.** The first mutant (every take gets a meter) failed exactly the one gate check and showed the DIG-2652 leak shape in its detail line. Make one mutant per invariant, and quote its failing line in the report.

**Added 2026-12-02 (stage 3 of the quick HUD, on the mini):**
- **A build behind `| grep error:` can fail without anyone seeing it.** `pnpm run build:recorder` printed "pnpm: No such file or directory", the filter dropped it, and the stale binary looked fresh. It was caught only because `git status` didn't list the binary. After any filtered build, check the artifact (its mtime, or `git status`), not the silence. pnpm has been on the mini since 2026-12-02 (lead).
- **An AVAssetReader decoding audio hung forever** when the main thread waited on it with a semaphore (`copyNextSampleBuffer` waiting on `readerOfflineMixer`). The suite sat at 1700% CPU, and the Bash tool moved it to the background at 180 s. ExtAudioFile (`ExtAudioFileOpenURL` with a float client format) reads an mp4's AAC track synchronously, and it matched ffmpeg astats to 0.01 dB. It returns an error for a file with no audio track.
- **A `FileHandle.readabilityHandler` that isn't cleared on an empty read spins a core** after the writer exits. The recorder suite's `Take` leaked one per finished take until `51c3ee4`. Copy the app's pattern: on empty data, set the handler to nil.
- **To see where a hung test process is stuck:** `sample <pid> 1`, then read the main thread's stack. It named the hang in one call.

These are traps I hit on 2026-11-13 while proving stages D and E. Each one cost a run or nearly produced a false claim.

- **A copied `/bin/sleep` is SIGKILLed on launch** ("Killed: 9"). A platform binary's signature doesn't survive the copy. To get a stand-in process with a chosen name (for example, to fake `WindowclipDev` for a pid and name check), compile one: `clang` a three-line `sleep(30)` C file into the wanted name. `test/doctor-suite/run.sh` does this.
- **Spotlight doesn't see bundles in the worktree.** `mdfind "kMDItemCFBundleIdentifier == '…'"` returned nothing for the dev bundle sitting in `app/build/`. So "mdfind lists only /Applications" says nothing about stray copies under `~/Code`. Positive control: query an id you know is in the worktree. To find stray bundles, list paths directly.
- **swiftc warnings contain the word "error"** ("this is an error in the Swift 6 language mode"), and the app prints about 40 of them. Grep for `error:`, or the filter dumps every warning into context and hides the real failure.
- **To prove a read-only run changed nothing:** snapshot every file in the target dirs (path, size, mtime) plus a hash of each log's last 4 KB, before and after. For the positive control, append one line in a fixture and show the snapshot catches it. Tool: `test/doctor-suite/snapshot.sh`. Joel's live app can write its log during the window, so a diff there needs its timestamps read before blaming the run.

Related: [[second-instance-audit]], [[testability-program]]

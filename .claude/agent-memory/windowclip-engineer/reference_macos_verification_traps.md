---
name: macos-verification-traps
description: Traps hit proving Windowclip work — copied platform binaries die, Spotlight misses worktree bundles, swiftc "error" noise, a grep filter hiding a missing tool, AVAssetReader audio hanging, EOF readabilityHandlers spinning, proving "nothing changed"
metadata:
  type: reference
---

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

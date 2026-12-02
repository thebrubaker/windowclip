---
name: voiceink-and-heatlog-for-scoring
description: How to read VoiceInk's dictation times and heatlog's per-sample cost read-only, with the calibration and traps found building the buffer helper's day scorer (2026-12-01)
metadata:
  type: reference
---

Both are ground truth for the feedback buffer (`buffer/score/score.py` in `~/Code/stage-studio-buffer`).

- **VoiceInk:** `~/Library/Application Support/com.prakashjoshipax.VoiceInk/default.store`, table `ZTRANSCRIPTION`, open with `file:…?mode=ro`. `ZTIMESTAMP` is Core Data time (+978307200 for epoch) and lands 0.1–1.9 s after the recording ends; the recording starts at the WAV's birth time = `ZTIMESTAMP − ZDURATION − that lag`. About 6–170 dictations a day.
- **heatlog:** `~/Library/Application Support/heatlog/heatlog.db` on the mini too (its README still says m3, and `notes/2026-11-06-baseline.md` is the m3's week, not comparable to the mini). 30 s samples: `samples(ts, dt, cpu_busy_s, gpu_util_pct)`, per-group `workload(ts, grp, cpu_s)` with `grp='WindowServer'`; cores = cpu_s / dt. A new helper lands in `other` unless it is in `topproc`'s top 10.
- **sqlite trap:** a number always compares below text, so `ZTIMESTAMP >= strftime('%s', …)` is silently false; cast to integer.
- **Built-in rm check:** `rm -rf "$d"` with `d="$out/$run"` is refused outright (not auto-allowable). Make fresh dirs with `mkdir` (fails if present) instead of clearing them.

Related: [[mini-daily-machine]], [[macos-verification-traps]]

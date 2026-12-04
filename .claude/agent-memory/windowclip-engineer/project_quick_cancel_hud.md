---
name: quick-cancel-hud
description: ⌘⇧; quick takes' mic meter and double-Esc cancel (built 2026-12-02/03, installed 12-03) — the Esc rulings and their cost, Joel's first real use, mic calibration, what only the test drive can prove; QUICK-RECORD.md has the as-built detail
metadata:
  type: project
---

Built on `feat/quick-cancel-hud` and installed by the lead on 2026-12-03 (tip `9e63209`): the pill's mic meter (`8e979e9`, `6639df7`) and double-Esc cancel (`9e63209`). QUICK-RECORD.md's "Stage 2 as built" and "Stage 4 as built" sections hold the mechanism. This note holds what the code can't say.

- **Esc is a ruling, scoped narrowly.** On 2026-11-12 (`f4ef08f`) Joel ruled that display takes leave Esc to the app being shown. On 2026-12-03 he reversed it for quick takes only ("lets do it all", in the lead's session). A quick take holds Esc while it records and while its after-stop step runs. Ordinary display takes still never hold it. Any change to that scope is his call, so cite both commits.
- **The hold during Transcribing has a cost, and it has already happened.** His first real use (log, 2026-12-04 08:09) shows one `esc once` 10 s after he stopped a 7-minute take, while `feedbacknotes transcript` ran. The app swallowed that press. The take copied normally 2.6 s later. Nothing shows whether he meant it for the pill or for his terminal (Esc interrupts Claude Code). Ask before tuning: dropping the hold during Transcribing would also drop the agreed "cancel during Transcribing".
- **Recents change:** a quick take enters recents when its after-stop step ends, not at save. That is how a late cancel leaves nothing behind. A quit mid-transcribe leaves that take out of recents, though its file stays on disk.
- **The double-press model is VoiceInk's** (2.27: 1.5 s window, both presses swallowed, "Press Esc again"). Its source is checked out locally (`RecorderPanelShortcutManager.swift`). Grep it rather than guessing when he compares to it.
- **Mic calibration from his real take** (ffmpeg astats, 0.5 s windows, numbers only): about -66 dBFS between words, -44 to -36 for speech. Hence "silent" below -80 in the recorder and a meter scale of -62..-30.
- **Testimony gets checked against the log.** The lead once said "a quick take shows no pill". The log's `stop requested (pill)` proved Joel clicks it.
- **Only the test drive proves:**
  - a real Esc through Carbon, and what it no longer reaches;
  - the file landing in the real Trash;
  - `feedbacknotes`' own children dying on cancel (SIGTERM reaches only the spawned pid);
  - real mic buffers moving the bars;
  - `mic lost` on an unplug;
  - the pill staying out of the file.

**Why:** the next engineer plans a click sidecar and a configurable quick-take shortcut on top of this. Both touch hotkeys and the quick path, where these rulings and costs live.

**How to apply:** for any hotkey or Esc change, start from the two rulings and the 12-04 log line, and route scope questions to Joel through the lead. For audio thresholds, measure on one of his takes (numbers, never content).

Related: [[pill-taste]], [[macos-verification-traps]], [[token-estimates]]

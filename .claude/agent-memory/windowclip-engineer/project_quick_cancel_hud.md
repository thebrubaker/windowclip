---
name: quick-cancel-hud
description: Esc cancel and the mic HUD for ⌘⇧; quick takes (2026-12-02) — why Esc is Joel's call (his 11-12 ruling), VoiceInk's double-Esc as the model, the measured mic floor; QUICK-RECORD.md holds the plan
metadata:
  type: project
---

Joel asked on 2026-12-02 for Esc to cancel a quick take (nothing copied to the clipboard) and for a VoiceInk-style HUD that proves his voice is being captured. The plan, rulings and stage 4 handover are in **QUICK-RECORD.md's follow-on section** on `feat/quick-cancel-hud` (worktree `~/Code/stage-studio-quick-hud`). Read that, not this, for state. Stage 3 (the recorder's level and mic lines) landed as `51c3ee4`.

- **Esc is Joel's own trade-off, not a bug.** Quick takes are display takes. On 2026-11-12 (`f4ef08f`) he ruled that display takes leave Esc to the app being shown ("a desktop demo often needs Esc"). Any global Esc during a take either swallows it everywhere (Carbon, no permission) or needs Input Monitoring or Accessibility. Even then the first press still reaches Claude Code, where Esc interrupts and a double Esc opens rewind. So the lead asks Joel before stage 2 starts.
- **"I think I have to press it twice" is VoiceInk's model.** VoiceInk 2.27 cancels on a double Esc within 1.5 s, swallows both presses while its panel is up, and shows "Press Esc again to cancel". The source is at `~/Code/voiceink-src` (`Features/Shortcuts/Coordination/RecorderPanelShortcutManager.swift`, `ShortcutMonitor.swift`), so you can grep it, not guess. The lead had read his words as his terminal reacting. Check the app he's comparing to before you interpret the words.
- **The lead's "a quick take shows no pill" was wrong.** The pill is up for every quick take, and the log line `stop requested (pill)` proves he clicks it. Testimony about what's on screen gets checked against the log.
- **Mic calibration from his real take** (ffmpeg astats, 0.5 s windows, numbers only): about -66 dBFS between words, -44 to -36 dBFS speech. So "silent" means below -80 (a dead input), and the meter scale is about -65 to -25.

**Why:** the next stage (UI, or Esc once Joel answers) starts from these facts. Re-deriving the Esc history or the mic floor costs a session.

**How to apply:** for any Esc or keyboard change, cite `f4ef08f` and lay out the permission trade-off first. For audio thresholds, measure on one of his takes (numbers, never content) before picking a value.

Related: [[mini-daily-machine]], [[macos-verification-traps]], [[voiceink-and-heatlog-for-scoring]]

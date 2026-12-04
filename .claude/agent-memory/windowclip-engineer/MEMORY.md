# windowclip-engineer memory

- [Testability program](project_testability_program.md) — PLAN.md is the source; D/E judgment calls (no prod-id runs, never exec Joel's binary)
- [Stage handover by plan file](feedback_stage_handover.md) — fresh engineers take later stages; update PLAN.md each stage; run doc commands verbatim
- [Second-instance audit](feedback_second_instance_audit.md) — trace singletons/AppSupport/note()/hotkeys; HOME can't sandbox; unified log mixes copies
- [stella from the m3](reference_stella.md) — no rg, ssh noise, sign on the m3, test-card-only rulings
- [Auto mode blocks the ad hoc app build](auto-mode-blocks-adhoc-app-build.md) — CLAUDE.md's `WINDOWCLIP_SIGN_ID=- ./app/build.sh` check was refused; ask the lead up front
- [Tests that pass on broken code](feedback_tests_that_pass_on_broken_code.md) — green on unfixed code (SIGPIPE, writer, lazy epoch, 1:1 geometry); prove red; test/mutant.sh
- [H.264 encoder limits](reference_h264_encoder_limits.md) — hardware flag is the rule, silent software fallback drops frames; ffmpeg -12903 misled; m3 vs stella; ABR target vs real screen bitrate
- [Synthetic seam and PSNR floors](reference_synthetic_seam_and_psnr.md) — barcode only in display takes; synthetic vs real A/A floors differ; pipelines that lied
- [macOS verification traps](reference_macos_verification_traps.md) — lazy globals; event clocks; 180 s cap; copied sleep dies; mdfind blind; grep hides a missing tool
- [Mac mini is the daily machine](project_mini_daily_machine.md) — since 2026-11-21; Developer ID there since ~12-01; no built-in mic (USB adapter default); tests ~200 s; CLI from ~/Code/windowclip
- [VoiceInk and heatlog for scoring](reference_voiceink_and_heatlog_for_scoring.md) — read-only ground truth for the buffer day; ZTIMESTAMP lag, heatlog tables, sqlite text trap
- [Quick-take meter and double Esc](project_quick_cancel_hud.md) — Esc rulings (11-12, 12-03), held during Transcribing swallowed a press 12-04; recents at after-stop end
- [Token estimates run low](feedback_token_estimates.md) — 2x low twice (150k vs 293k, 90k vs 200k); double the gut figure; Read before Edit
- [Pill taste](feedback_pill_taste.md) — calm when fine, colour only on a warning word; show pill-render sheets before wiring
- [Events sidecar and shortcut](project_events_sidecar.md) — v1 schema predates the build; transcript mode ignores cursor; VoiceInk's tap can hold ⌘; anyway

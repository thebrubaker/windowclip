# windowclip-engineer memory

- [Testability program](project_testability_program.md) — PLAN.md is the source; D/E judgment calls (no prod-id runs, never exec Joel's binary)
- [Stage handover by plan file](feedback_stage_handover.md) — fresh engineers take later stages; update PLAN.md each stage; run doc commands verbatim
- [Second-instance audit](feedback_second_instance_audit.md) — trace singletons/AppSupport/note()/hotkeys; HOME can't sandbox; unified log mixes copies
- [stella from the m3](reference_stella.md) — no rg, ssh noise, sign on the m3, test-card-only rulings
- [Auto mode blocks the ad hoc app build](auto-mode-blocks-adhoc-app-build.md) — CLAUDE.md's `WINDOWCLIP_SIGN_ID=- ./app/build.sh` check was refused; ask the lead up front
- [Tests that pass on broken code](feedback_tests_that_pass_on_broken_code.md) — parent-death/SIGPIPE and writer-failure cases went green unfixed; prove red by hand first
- [H.264 encoder limits](reference_h264_encoder_limits.md) — hardware flag is the rule, silent software fallback drops frames; ffmpeg -12903 misled; m3 vs stella; ABR target vs real screen bitrate
- [Synthetic seam and PSNR floors](reference_synthetic_seam_and_psnr.md) — barcode only in display takes; synthetic vs real A/A floors differ; pipelines that lied
- [macOS verification traps](reference_macos_verification_traps.md) — copied /bin/sleep dies; mdfind blind; a grep filter hides a missing tool; AVAssetReader hang; EOF handler spin
- [Mac mini is the daily machine](project_mini_daily_machine.md) — since 2026-11-21; Developer ID there since ~12-01; no built-in mic (USB adapter default); tests ~200 s; CLI from ~/Code/windowclip
- [VoiceInk and heatlog for scoring](reference_voiceink_and_heatlog_for_scoring.md) — read-only ground truth for the buffer day; ZTIMESTAMP lag, heatlog tables, sqlite text trap
- [Quick-take Esc cancel and mic HUD](project_quick_cancel_hud.md) — Esc is Joel's 11-12 ruling; VoiceInk double-Esc model + source path; mic floor −66 dBFS
- [Token estimates run low](feedback_token_estimates.md) — I said 150k, harness counted 293k; double the gut figure at checkpoints

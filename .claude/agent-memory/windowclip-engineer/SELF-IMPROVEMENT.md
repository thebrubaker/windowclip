# Self-improvement log — windowclip-engineer

Last meta-review: 2026-12-04 (log started 2026-11-13)

## 2026-11-13 — first project memories
- **Change:** four memories written in the lead's memory stage: testability-program, stage-handover-by-plan-file, second-instance-audit, stella-from-the-m3
- **Where:** memory
- **Trigger:** first dispatch (plan plus stage A), handed over at about 250k tokens
- **Type:** scenario
- **Revisit hypothesis:** the next engineer on this program starts from PLAN.md without asking the lead for a retyped brief. A second-instance question gets answered by tracing singletons, not by trying a sandboxed HOME.

## Pending (light pass, 2026-11-13)
- Doc commands run verbatim caught a trap that sat in my own agent definition (zsh `log` builtin). n=1. If verbatim runs keep finding traps in a definition or brief, consider making it a standing step in the agent definition's Proof section.

## 2026-11-13 — stages B and C memories
- **Change:** three memories (tests that pass on broken code, H.264 encoder limits, synthetic seam and PSNR floors); refreshed testability-program
- **Where:** memory
- **Trigger:** the parent-death case went green twice on unfixed code; ffmpeg's -12903 had misled the plan's size rule
- **Type:** scenario
- **Revisit hypothesis:** the next death, signal or failure case gets seen red by hand before it's trusted, and nobody re-derives the macroblock rule

## Pending (light pass, 2026-11-13, stages B and C)
- **Missing instrument (proposed, not built):** I wrote the A/B PSNR comparison (N takes per recorder build, ffmpeg `psnr` against take 1, average and per-frame minimum, a control build) inline twice: synthetic frames in B, a real window in C. The first version's md5 column lied. A committed `test/ab-compare.sh <recorderA> <recorderB> <target> [n]` would cost about 30 lines. It would have saved rebuilding the rig in each stage and the untrusted column. Build it the next time a stage needs an A/B.
- zsh traps bit twice in one session (`PIPESTATUS`, an unsplit `$G`) despite the global CLAUDE.md warning. n=1 for this agent. If it recurs, run multi-step probes under `bash -c`, or name it in the agent definition.

## 2026-11-13 — light pass after stages D and E (pending)
- **pending, instrument:** a `test/compile.sh [arch]` that runs `identity.sh swift` and then swiftc on app/Sources, printing only `error:` lines. I hand-rolled this mktemp + table + swiftc chain at least 5 times in D and E, and the first filter was wrong (it grepped `error`). Proposed, not built. It would have prevented the noisy context dumps and the misleading filter.
- **pending, scenario:** I overran the "checkpoint at about 20 minutes" mark by a few minutes, twice, to hand over a committed tree instead of a dirty one. The lead didn't object either time. That's n=1, so it isn't a rule.

## 2026-12-02 — quick HUD stages 1 and 3 (full pass, first meta-review)
- **Change:** a new memory, quick-cancel-hud (Esc is Joel's ruling in f4ef08f; VoiceInk's double Esc is the model, source at ~/Code/voiceink-src; mic floor -66 dBFS). macos-verification-traps gained three traps (a grep filter hid a missing pnpm; AVAssetReader hung, use ExtAudioFile instead; an EOF readabilityHandler spins). mini-daily-machine gained its audio inputs and test time. A new feedback memory, token-estimates.
- **Where:** memory
- **Trigger:** the lead's brief said "no pill" and read Joel's "press it twice" as his terminal reacting; the log and VoiceInk's source settled both. The suite hung at 1700% CPU. The recorder binary looked rebuilt but wasn't. I reported 150k tokens; the harness counted 293k, and stage 4 went to a fresh engineer.
- **Type:** scenario (each n=1), except that the testimony check against the log is now n=2 with the first-launch note in mini-daily-machine
- **Revisit hypothesis:** the next Esc or keyboard plan cites f4ef08f without re-deriving it; no filtered build is reported done without checking the artifact; my checkpoint token figures land within about 30% of the harness count.

## 2026-12-02 — look-back
- **Recall:** used this run were tests-that-pass-on-broken-code (it drove the 5 mutant controls, and every one went red where it should), stage-handover-by-plan-file (QUICK-RECORD.md updated each stage) and macos-verification-traps (`grep error:`). Not needed: second-instance-audit, stella, h264, PSNR. They are domain-specific, not dead.
- **Friction:** `sd` treats a replacement that starts with `- ` as a flag and exits non-zero, changing nothing. Hit once while editing MEMORY.md; n=1, use Edit for markdown list lines.
- **Pending zsh item (11-13):** no recurrence. I ran multi-step probes under `bash -c` this time. Leave it pending.
- **Proposed instruments still unbuilt:** ab-compare.sh and compile.sh. Neither recurred (no A/B, no app compile this run).

## 2026-12-02 — missing instrument: a mutant runner (proposed, recurred)
- **Change:** proposed `test/mutant.sh <suite run.sh> <file in cmd/ or app/> <find> <replace>`, about 25 lines. It copies the tree to mktemp, applies one literal replacement, refuses unless exactly one line differs (and prints that diff), runs the suite on the copy, and exits 0 only if the suite FAILED, printing the FAIL lines.
- **Where:** instrument (proposed, not built: out of this brief's scope at the wrap-up)
- **Trigger:** I hand-rolled 5 mutant trees this run (cp -R, an sd edit, diff, run.sh <tree>, grep FAIL), and one sd edit needed an -A fallback. Stage C did the same by hand, and CLAUDE.md carries it as a manual recipe (`guard true else {`). That makes n=2 across sessions.
- **Revisit hypothesis:** if built, positive controls become one line each and the "exactly one line changed" claim is checked by the tool, not by my eye. If I hand-roll a mutant a third time, escalate to the lead instead of re-logging.

## 2026-12-04 — quick HUD stages 4a, 4b and 2 (full pass)
- **Change:**
  - quick-cancel-hud rewritten as built: the Esc rulings and scope, the 12-04 log line where the Transcribing hold swallowed a press, recents timing, and what only the test drive proves.
  - New feedback memory pill-taste (Joel: "way too colorful"; colour only on a warning word).
  - token-estimates updated with a second miss, plus the Read-before-Edit habit.
  - macos-verification-traps gained `sh -c` children holding the pipe, stubs shared with old trees, and one mutant per invariant.
- **Where:** memory
- **Trigger:**
  - Joel's colour correction on the 4a sheet.
  - I said 90k tokens; the harness counted 200k.
  - The Edit read gate fired six times after cat/sed reads.
  - A slow probe command needed `exec`.
  - The 12-04 log showed `esc once` during Transcribing.
- **Type:** principle for the token bias (seen twice); scenario for the rest
- **Revisit hypothesis:**
  - The next pill change is shown neutral first, without a colour correction from Joel.
  - My checkpoint figures, after doubling, land within 30% of the harness count. The 12-02 hypothesis failed: 90k vs 200k.
  - No Edit read-gate retries.

## 2026-12-04 — look-back
- **Recall:** tests-that-pass-on-broken-code drove three mutant controls; each failed exactly where it should. stage-handover-by-plan-file kept QUICK-RECORD.md current every stage. quick-cancel-hud's f4ef08f note framed stage 2.
- **Friction:** the token-estimates memory was recalled but didn't change the estimate I gave at the 4a stop. A memory alone doesn't fix a calibration habit, so the rule is now "double, then say so".

## 2026-12-04 — missing instrument: the mutant runner, third hand-roll (escalated)
- **Change:** none built. Escalated to the lead per the 12-02 entry's own rule.
- **Where:** instrument (proposed, 12-02 spec unchanged: `test/mutant.sh <run.sh> <file> <find> <replace>`, about 25 lines)
- **Trigger:** two more hand-rolled mutants this run (every take gets a meter; cancel never marks the take). Each was cp -R, a python replace with an assert, then the probe on the copy. That makes n=3 across sessions.
- **Type:** principle
- **Revisit hypothesis:** once built, a positive control is one line, and the tool checks "exactly one line changed".

## 2026-12-04 — the mutant runner, built and used (closes the escalated proposal)
- **Change:** built `test/mutant.sh` (commit `7dd51f3` on `feat/quick-take-events`), documented in CLAUDE.md's Test section in place of the hand recipe. It also refuses a suite exit with no FAIL line, so a mutant that doesn't compile can't count as a bite.
- **Where:** instrument (built)
- **Trigger:** the lead granted it as the first piece of the events stage. Used for 18 mutants across the recorder, session, shortcut and doctor suites in one session.
- **Type:** principle (n=3 hand-rolls before it existed)
- **Revisit hypothesis:** no more hand-rolled mutant trees. It already paid off: two recorder mutants did NOT bite on the first run (a lazy global epoch; a warm-up case that never sent a late back-dated click), and both were test weaknesses, fixed before the stage closed.

## 2026-12-04 — memory pass: events sidecar and shortcut
- **Change:** new `project_events_sidecar.md` (the 11-28 schema predates the build; transcript mode ignores cursor; VoiceInk's tap can hold a key we registered; Joel's display is 1:1); added to `reference_macos_verification_traps.md` (lazy Swift globals, real vs constructed event timestamps, the 180 s foreground cap); added to `feedback_tests_that_pass_on_broken_code.md` (the two non-biting mutants, 1:1 geometry).
- **Where:** memory
- **Trigger:** the stage-1 brief never mentioned the existing schema, found only by reading feedbacknotes; a mutant that passed because of a lazy global; three foreground waits moved to the background at 175 s.
- **Type:** scenario (each seen once), except the foreground-cap friction, seen in this session four times
- **Revisit hypothesis:** the next quick-take input dispatch opens PLAN-EVENTS.md and the schema before planning; long suites are launched with run_in_background from the start, with no foreground until-loops.

## Pending (light pass, 2026-12-04)
- **Hand-rolled, judged not instruments yet:** a feedbacknotes `load_sidecar` oracle run under uv, and a host-clock line feeder (scratch only). Each was used once. If a second sidecar change needs the reader check, move the oracle into the repo as an opt-in step (it can't run in the public suite: it needs the private video repo).
- **Session suite at ~222 s:** a `--only <case>` filter on `test/session-probe/run.sh` (it builds A and B and runs every case) would let a stage run its own cases inside the foreground cap. Proposed, not built; the lead decides.

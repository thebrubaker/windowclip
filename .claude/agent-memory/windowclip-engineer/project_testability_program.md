---
name: testability-program
description: The 2026-11 testability program (doctor, dev identity, stella, Swift suite, recorder fixes) — its plan and rulings live in PLAN.md on feat/testability; where it stood when I handed over
metadata:
  type: project
---

The testability program's single source is **`PLAN.md`** at the root of branch `feat/testability`. That file holds the status table, the lead's rulings, each part's shape, files and proof, and Joel's one-time step on stella. Start any stage there, then read `CLAUDE.md` and the code. Don't rebuild the plan from a brief.

- **Where things stood.** I planned all of it and landed stage A (`306711c`: CLAUDE.md v1, PLAN.md, `.gitignore`) on 2026-11-13, in worktree `~/Code/stage-studio-testability`. The lead gave stage B (the suite) to a fresh engineer, because my context was about 250k tokens. A second engineer landed B (suite, `2507ab6`) and C (recorder fixes, `0f9ddad`/`227068c`) the same evening; D (dev identity) went to a fresh engineer at about 260k.
- **Why:** after the DIG-2652 leak, the app had to become debuggable and testable without Joel's installed copy. He approved the whole package.
- **Stages D and E (2026-11-13, `3524e0f` to `3ff2d66`)** were landed by one fresh engineer from PLAN.md alone, in about 25 minutes per stage. The lead confirmed these judgment calls, which the code doesn't explain:
  - **Nothing runs under the prod bundle id**, not even a probe that only prints paths. CLAUDE.md's "never a second instance under his id" was read strictly. So prod's mapping is proven through the pure `resolve` function, and dev and unknown ids through real `/tmp` bundles. **Why:** a second copy of his id is the hazard the program exists to remove. For the same reason the lead had the Developer ID prod build in `app/build` trashed right after its checks: LaunchServices or `open -a` could resolve to it.
  - **Joel's binary is never executed to probe it.** Not even with an unknown flag that exits 64, until his build advertises `AppDoctor` in its plist. The CLI reads the plist instead. **Why:** ruling 2 allows `--doctor` against his app only once his build has it.
  - **Signing:** the ad hoc build was never retried. The Developer ID build raised no keychain prompt in 5 runs, each under `timeout 5m` on the lead's go.
  - **Proof rungs left open for F:** the app's wiring of `state.json` and dev commands has only been compiled; no running app has exercised it.
- **How to apply:**
  - Re-check the branch and `origin/main` before trusting the status table. Later stages may have landed.
  - The table only stays true if each stage updates it.
  - The rulings bind the work, and the lead can change them. The ones that bite hardest are about stella: no microphone, no whole-display takes, record only the test card window, compile and sign on the m3. See also the stella note.
  - Quitting the app mid-take used to discard it. That's fixed in C and proven only on the probe's stand-in; a real app quit mid-take is still unproven.

Related: [[stage-handover-by-plan-file]], [[second-instance-audit]], [[stella-from-the-m3]]

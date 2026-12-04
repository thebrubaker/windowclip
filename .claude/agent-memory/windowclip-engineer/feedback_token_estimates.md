---
name: token-estimates
description: My own token estimates run about half of what the harness counts; the lead plans stage handovers on that number, so double it and say so
metadata:
  type: feedback
---

On 2026-12-02 I told the lead about 150k tokens at the end of quick-HUD stage 3. The harness counted about 293k. The lead then gave stage 4 to a fresh engineer instead of me.

**Why:** the lead decides who takes the next stage from the count I report. An estimate that's 2x low means it plans a stage I'll run out of room for. Big tool outputs (VoiceInk source reads, suite logs, sampled stacks) and long reports grow the count faster than I notice.

It happened again on 2026-12-03 (quick-HUD stage 4a): I said about 90k, and the harness counted about 200k. So the bias holds at roughly 2x, and doubling is the minimum correction.

**How to apply:**
- When a checkpoint asks for tokens, double my gut figure, or give it as a range with that bias named.
- Keep suite output in files and read only the FAIL/summary lines. That was the cheapest part of this run.
- The other cheap habit: open with the Read tool any file I'll Edit. A file only `cat`ed or `sed`ed through Bash fails Edit's read gate. That cost a retry round six times in one session.

Related: [[stage-handover-by-plan-file]]

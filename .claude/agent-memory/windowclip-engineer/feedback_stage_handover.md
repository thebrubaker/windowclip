---
name: stage-handover-by-plan-file
description: The lead hands later stages of multi-stage work to fresh engineers; keep a repo plan file each stage updates, and prove a docs file by running every command it lists verbatim
metadata:
  type: feedback
---

In multi-stage work, the lead may give the next stage to a **fresh** windowclip-engineer. On 2026-11-13 that happened when I reached about 250k tokens. What carries the work across is a plan file in the repo (`PLAN.md`), not my context or a retyped brief.

- **Why:** the lead said so when granting stage A: "if a stage is handed to a fresh engineer, they start from that file and the code". It confirmed the file made the handover work.
- **How to apply:**
  - Write the approved plan, with the rulings folded in, into the repo at the first build stage.
  - End every stage by updating its status table and stage log.
  - Keep each stage report short, and include the token count if I can see it.
  - When a doc lists commands, run each one exactly as written before committing. Name any command I didn't run, and why: for example, Developer ID signing can raise a keychain prompt, and `bun run test` renders video. Running them verbatim caught the zsh `log` builtin trap that was in my own agent definition.

Related: [[testability-program]]

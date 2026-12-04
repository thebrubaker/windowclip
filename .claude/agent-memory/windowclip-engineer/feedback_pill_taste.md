---
name: pill-taste
description: Joel's taste for the recording pill — calm when fine, colour only on a warning word; judged from offscreen pill-render sheets, never a shown window
metadata:
  type: feedback
---

On 2026-12-02 Joel looked at the first meter sheet and said it was "just way too colorful, so I would dampen down the use of color a little bit". That version tinted the capsule ring and the mic icon amber or red in warnings. The approved version ("ya looks good", 2A) keeps everything white or grey and puts colour only on the warning word ("No sound" amber, "No mic"/"Mic lost" red, at 0.85). The red recording dot is the one standing colour. He said nothing about the pill growing to about 408 pt, and the lead read that as fine.

**Why:** the pill sits on his screen through every take. It should read as calm unless something is wrong, and a warning still has to be noticed.

**How to apply:**
- New pill states start neutral. Add colour to one small element only when it carries a warning.
- Show Joel a side-by-side sheet from `app/tools/pill-render/run.sh` (dark and light backdrops, native 2x, in Scratch) before wiring anything. That is the approved design surface. A shown window or `--debug-show` needs his go.
- Keep every part fixed-width within a take, so the capsule never twitches.

Related: [[quick-cancel-hud]]

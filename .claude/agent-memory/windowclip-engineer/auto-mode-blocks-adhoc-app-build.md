---
name: auto-mode-blocks-adhoc-app-build
description: Auto mode refuses CLAUDE.md's ad hoc bundle build check (WINDOWCLIP_SIGN_ID=- ./app/build.sh + --help + rm -rf app/build); plan around it
metadata:
  type: project
---

On 2026-11-13 (stage B, DIG-2650) auto mode denied CLAUDE.md's "check that the app bundle builds without Joel's signing identity" block as one command (`WINDOWCLIP_SIGN_ID=- ./app/build.sh`, then `--help` on the bundle, then `rm -rf app/build`), under Destructive or Unwanted Actions. It was probably the bundle carrying Joel's bundle id, or the `rm -rf`; untested which.

**Why:** a stage that has to prove `build.sh` still works can't do it alone. Asking for it late costs a round trip with the lead.

**How to apply:** when a brief needs the bundle build, name it as a blocked step in the plan-stage report, so the lead can clear it or run it. Until the dev identity lands (PLAN.md part D), the recorder's minos claim stands on `pnpm run build:recorder` plus `otool`, because `build.sh` only copies `cmd/recorder/recorder`. Re-test whether the block holds once `build.sh --dev` exists.

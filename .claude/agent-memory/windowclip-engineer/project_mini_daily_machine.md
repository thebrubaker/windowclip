---
name: mini-daily-machine
description: Since 2026-11-21 Joel's daily machine is the Mac mini (not the m3); how Windowclip got onto it, what the mini lacks (no Developer ID), and where the daily CLI and skill live (~/Code/windowclip)
metadata:
  type: project
---

Joel moved to the Mac mini (hostname `Joels-Mac-Mini`) as his daily driver on 2026-11-21. Rails that say "the m3" about his live app now mean the mini. The m3 is reached as `ssh mac`.

- **Audio on the mini (2026-12-02, `system_profiler SPAudioDataType`):** there is **no built-in mic**. The inputs are `USB MIC/INPUT Adapter` (the system default that day), `Shure MV7` and `MOTIV Mix Virtual`. The recorder opens the default input, so a take records whatever is default, and an unplugged adapter means a different mic or none. The user TCC.db (Microphone rows) can't be read from the agent shell; the system TCC.db can.
- **Tooling (2026-12-02):** the full `bun run test` takes about 200 s here (session about 150 s), which is past the Bash tool's 180 s foreground limit. pnpm was missing until the lead installed it that day (12.25.1, under nvm's node).
- **Update 2026-12-01: the Developer ID is on the mini now.** `security find-identity -v -p codesigning` lists `Developer ID Application: Joel Brubaker (UQ27DB7N8K)`, and signing the buffer helper with it (`--timestamp`, hardened runtime) raised no keychain prompt. The "no identity" lines below are history.
- **How the app got there:** an rsync of the m3's own `/Applications/Windowclip.app` (0.3.0, `AppBuildSHA 3ff2d66`, whose tree equals `origin/main` `ade7e8a`), not a build. The mini has **no codesigning identity** (`security find-identity -p codesigning` lists 0), so a build there would be ad hoc and would lose the TCC grants on every rebuild. Builds happen on the m3 until the identity moves, and are copied over.
- **The first launch went quickly.** Joel was at the screen and clicked through the setup window's Screen Recording and Microphone rows within 2 s of launch. He had both grants and a relaunch done in about 20 s, before I could report a stop. Read the log before you plan a permission stop.
- **Settings carried over:** `Backgrounds/` and `background.json` came from the m3, so takes read `background … (from: saved)`. `recents.json` stayed on the m3.
- **The stale cask is the trap.** `digitalpine/tap/stage-studio` is still 0.2.0 and still listed in `~/Code/machines/mini-setup/Brewfile.apps`, so a `brew bundle` would bring Stage Studio back.
- **Daily CLI and skill (Joel approved, 2026-11-21):** the CLI and skill run from `~/Code/windowclip`, a dedicated clone on `main`. `bun link` there puts `~/.bun/bin/windowclip` on PATH, and `~/.claude/skills/windowclip` links into the clone. Since PR #5 the skill calls `windowclip` from PATH. `~/Code/stage-studio` stays Joel's DIG-184 checkout: never `cd` there to reach the CLI. Agent takes default to `~/Movies/Windowclip/` (PR #6); his ⌥⌘R takes go to the Desktop. The m3 still has the old setup.

**Why:** the next install or rebuild on the mini starts here, not from a cask or from `build.sh`.

**How to apply:** check `gaps.md` § "Windowclip and MOTIV Mix" in `~/Code/machines/mini-setup`, and `pgrep -lx Windowclip` plus the log, before touching the installed app.

Related: [[testability-program]], [[second-instance-audit]]

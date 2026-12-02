---
name: second-instance-audit
description: How to find everything a second Windowclip instance (or any probe) would touch on Joel's machine — trace singletons, AppSupport, note()/Log, Carbon hotkeys; HOME can't sandbox it; the unified log mixes instances
metadata:
  type: feedback
---

Before running any copy of the app or its pieces beside Joel's installed one, list what it would touch by tracing its code. The bundle id alone doesn't answer that.

- **What to trace:**
  - every `.shared` singleton (`RecentRecordings`, `Backgrounds`, `HotkeyManager`);
  - everything built on `AppSupport` (socket, recents, backgrounds, `background.json`);
  - `note()`, which writes to the log file;
  - `ControlServer.start`, which unlinks the socket without checking it first;
  - Carbon hotkeys, including Esc while a pill is up.
- **The trap is in the debug modes.** They write into Joel's state even without a socket: `--debug-record` adds to his recents.
- **Why:** reading this on 2026-11-13 is what showed the "second instance" risk is wider than the socket. That reshaped the test identity design (`PLAN.md` part D) so that only the prod bundle id maps to prod paths.
- **How to apply:**
  - **A sandboxed `HOME` is not a way out.** I measured that it doesn't move Application Support (the details are in CLAUDE.md), so instances can only be kept apart by name.
  - **The unified log can't tell copies apart by name.** `process == "Windowclip"` also matches my own shell runs of a build, so separate instances by pid before reading a lifetime from the log.
  - **A safe way to execute Joel's binary read-only:** the app parses its arguments before `NSApplication` starts, and an unknown arg exits 64. So probing an old build with a new flag is harmless.

Related: [[testability-program]]

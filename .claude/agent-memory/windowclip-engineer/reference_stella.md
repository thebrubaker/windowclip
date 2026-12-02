---
name: stella-from-the-m3
description: Working on stella-macbook for Windowclip — what the shell there lacks, ssh noise, why builds are compiled and signed on the m3, and the rulings that bound recording there (checked 2026-11-13)
metadata:
  type: reference
---

These are the facts behind Windowclip work on `stella-macbook` (`ssh stella`), checked read-only on 2026-11-13. The binding rulings are in `PLAN.md`. Re-check the facts before relying on them.

- **Its shell:** user `stella` is at the console, macOS 26.7.3, x86_64.
  - **There is no `rg`**, so use `grep -E` in remote commands. A pipe through `rg` fails with "command not found" and returns nothing.
  - Bun is at `~/.bun/bin/bun` and ffmpeg at `/usr/local/bin/ffmpeg`. Neither is on a bare ssh PATH for certain, so call them by path.
- **ssh noise:** every call prints a post-quantum key-exchange warning on stderr. Filter it out (`grep -v -E 'post-quantum|store now|upgraded|pq.html'`) so it doesn't read as an error.
- **Builds are compiled and signed on the m3.**
  - `swiftc -target x86_64-apple-macosx15.0` builds both the recorder and the app on the m3 (SDK 27.2).
  - The Developer ID only exists in the m3's keychain. An ad hoc signature made on stella would change on every rebuild and lose the Screen Recording grant each time.
  - Copy the build with rsync, which sets no quarantine, and launch it with `ssh stella open -a …` so the app is its own responsible process.
- **Its screen shows Stella's live iMessage threads.** So:
  - record the test card window only, never the whole display;
  - no microphone;
  - never touch Messages, `stella-send` or focuskit.
- **Display:** the built-in 3072×1920 panel. Display sleep was held off by someone else's `caffeinate`, so don't count on that lasting.
- `~/Applications` already holds other agents' test apps (for example `Studio Testing.app`). Leave them alone.

Related: [[testability-program]]

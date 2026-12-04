---
name: events-sidecar
description: The quick-take events sidecar and configurable shortcut (2026-12-04) — the v1 schema predates the build, the reader's fast path ignores cursor data, VoiceInk's tap can hold a key we registered; PLAN-EVENTS.md is the source
metadata:
  type: project
---

Quick takes write `<stem>.events.jsonl` (cursor polled in the recorder, clicks and scrolls from the app's global mouse monitor, never keys), and the quick-take keys are configurable (`"shortcut"` in quick-record.json). Built on `feat/quick-take-events`; **`PLAN-EVENTS.md` holds the design, rulings, proofs and what only the test drive proves.** Read it, not this, for state.

Facts the code doesn't say:
- **The contract existed before the build.** A windowclip-engineer drafted `windowclip-events` v1 on 2026-11-28 in the video repo (`rig/windowclip-events.schema.json` + README), and feedbacknotes' `find_sidecar`/`load_sidecar` already read it. The stage-1 brief didn't mention it; I found it only by reading feedbacknotes. The repo's `docs/windowclip-events.schema.json` is now canonical.
- **`feedbacknotes transcript` (the after-stop command, what gets pasted) reads no cursor data.** Only the full `feedbacknotes <video>` run uses the sidecar. Getting gestures into the paste is the video owner's change, not ours.
- **VoiceInk takes its keys through a session-level head-insert event tap that swallows matches.** Carbon `RegisterEventHotKey` for the same keys can still succeed, so "registered cmd+;" in our log doesn't prove a press reaches us. Dictation must move off ⌘; before the swap.
- **Joel's display maps one point to one video pixel** (1920×1080 points at 2×, quick takes 1920×1080). A points/pixels bug is invisible there; tests use 1512×982 points recorded at 1920×1246.
- Lead's rulings (2026-12-04): no permission probe that could prompt; clicks via the global monitor; drop pill clicks; scroll counts; `"events"` default on; a bad hand-edited shortcut falls back to the default and says so.

**Why:** the test drive (install, ⌘; swap) and the reader-side naming of gestures both start from these.

**How to apply:** before touching quick-take input, read PLAN-EVENTS.md and the schema; check that `RegisterEventHotKey` success is not taken as proof of a working key.

Related: [[quick-cancel-hud]], [[tests-that-pass-on-broken-code]], [[macos-verification-traps]]

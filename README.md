# windowclip

A tiny macOS CLI that records a window and outputs a polished MP4 — single window, isolated from notifications and other apps, composited onto a vibrant background with rounded corners and a soft drop shadow. Built to be driven from a Claude Code chat as much as from the terminal.

Replaces Screen Studio ($89/yr) and OBS (heavy) for one specific need: "I want a clean shareable clip of this thing on my screen, right now, without opening any software."

**Mac-only.** Tested on Apple Silicon, macOS 15+.

---

## What it does

```bash
# in any Claude Code session, with the windowclip skill loaded:
you:    let's record a clip of this Linear ticket
claude: [identifies your Linear window, asks the app to record it]
        [a pill appears bottom-center: "Claude · Recording Linear…" 3 · 2 · 1]
        "Recording. Say stop when done."
you:    [demo your thing, then come back to claude]
        stop
claude: "Done. out/linear-dig228-20260516-105132.mp4"
```

The pill is not decoration. Any recording — yours or Claude's — is visible while it
happens and dies on `esc`. That's the precondition for letting an agent start one.

Output:

- 1920×1080 H.264 MP4 with mic audio
- Only your target window — overlapping windows, notifications, the dock, the menubar all stay out
- The window has its native rounded corners, with a soft drop shadow, on the background you picked (the Big Sur Color Day wallpaper until you pick another)

Or use it as a plain CLI without Claude — see below.

---

## Quick install

You need:

- macOS 15 or later (Sequoia / Tahoe)
- Xcode Command Line Tools: `xcode-select --install`
- [Bun](https://bun.sh): `curl -fsSL https://bun.sh/install | bash`
- ffmpeg (optional, only for debugging frame extraction): `brew install ffmpeg`

Then:

```bash
git clone https://github.com/thebrubaker/windowclip.git
cd windowclip
bun install
pnpm run build      # compiles the three Swift binaries
```

That's it. The binaries land in `cmd/clicks/clicks`, `cmd/windows/windows`, `cmd/recorder/recorder`.

---

## One-time permission setup

Recording routes through `/Applications/Windowclip.app`, so **the permissions live on the app**, granted once. Because the bundle id is frozen and the app is signed with a real Developer ID, those grants survive every rebuild — see [the hotkey app](#3-the-hotkey-app-no-claude-session-needed).

**You should not need this section.** On first launch the app checks both grants and, if either is missing, puts up a setup window that says what's missing and offers the one action that state allows — request it, open the exact System Settings pane if macOS won't prompt again, or relaunch once a Screen Recording grant has arrived (a grant doesn't reach a process that was already running). If both grants are already in place the app stays invisible, as it does the rest of the time. Settings has the same rows any time, under **Status**, for the case where a grant gets revoked later. The table below is what that window is automating, kept here as the reference.

macOS will also raise its **own** capture-consent dialog when a recording starts, even with Screen Recording granted. That is macOS being careful, not a fault — the setup window forecasts it so it doesn't read as the app being broken.

| Permission | Granted to | Why | Symptom if missing |
|---|---|---|---|
| **Screen Recording** | Windowclip.app | ScreenCaptureKit needs this to capture window pixels | Recordings come out blank / black, no error |
| **Microphone** | Windowclip.app | AVCaptureSession needs this for audio | Video has no audio track |
| **Accessibility** | Windowclip.app | Quick record's auto-paste posts ⌘V into the app in front, and a window you pick is brought to the front | The text is copied but not pasted. A picked window can stay behind another from the same app |

macOS asks for Accessibility once, after the first take that needed it: a quick take that would have pasted, or a recording whose window couldn't be brought to the front. **Allow Accessibility…** in the icon's menu asks too, and is there until it's granted. The setup window doesn't ask for it. The hotkeys use Carbon's `RegisterEventHotKey` and the control surface is a Unix socket, so neither adds an Accessibility, Input Monitoring, Automation, or firewall prompt.

**`--headless` is the exception.** It bypasses the app and spawns the recorder inside your shell, so the grants it needs are the ones on *your terminal app* (Terminal, iTerm, cmux…) — Screen Recording and Microphone as above, plus **Accessibility** and **Input Monitoring** for the click/cursor track. Input Monitoring doesn't take effect until you restart the terminal. Consolidating onto the app is precisely what makes this table shorter for everyone else.

---

## One engine, three front doors

There is only one recording engine now: the app. The hotkey, the CLI and Claude are three ways to ask it for a recording, and **every one of them puts the pill on screen**. A recording you can't see and can't kill isn't something this tool knows how to make.

### 1. From a Claude Code chat (the intended UX)

The repo ships with a Claude skill at `.claude/skills/windowclip/SKILL.md`. Open the repo (or any project that has windowclip installed) in Claude Code, and ask Claude to record something:

> *"Let me record a clip of what we just built."*

Claude will:

1. Enumerate your open windows
2. Pick the relevant one contextually, or ask which one if it's ambiguous
3. Ask the app to start recording — launching it first if it isn't running
4. Tell you "recording — say stop when done", once the app confirms capture actually began
5. When you say stop, run `windowclip stop`; the app finalizes the MP4
6. Tell you where the output landed

What you see: the pill, ringed in violet and credited **"Claude · Recording Safari…"** through the countdown, then **"Claude · 0:07"** while it captures. A human-started session has neither the ring nor the credit — that difference is the whole reason an agent is allowed to start one at all. The record dot stays red either way: red means "capturing right now", whoever asked.

`esc`, the pill's **Stop**, and `⌥⌘R` end Claude's session exactly as they end yours, and Claude is told plainly that you did it rather than being handed a missing file.

### 2. From the terminal directly

The CLI drives the same app, so a terminal recording gets the same pill and the same physical controls.

```bash
# fixed-duration recording of the frontmost non-terminal window
bun run cli --duration 8 --output ./demo.mp4

# fixed duration, targeting a window by title substring
bun run cli --duration 10 --window "Linear" --output ./demo.mp4

# open-ended: returns as soon as capture is underway, then stop when you like
bun run cli --duration 0 --window-id 8387 --output ./demo.mp4
bun run cli stop

# the whole screen instead of a window (the menu-bar display, or an id)
bun run cli --duration 10 --display main --output ./desktop.mp4
```

`start` never answers optimistically — it holds until the countdown has run out, so you learn `recording` or `cancelled`, not a "started" you vetoed a second later. Exit codes say which: **3** busy (a session is already live — it will never queue or preempt), **4** cancelled by hand, **2** the app isn't running, **1** everything else.

```bash
bun run cli status          # what the app is doing, as JSON
bun run cli cancel          # abort and delete the partial file
bun run cli list-windows    # on-screen windows as JSON
bun run cli list-displays   # connected displays as JSON (displayId, name, size)
bun run cli --headless ...  # bypass the app entirely (see below)
```

**`--headless`** spawns the recorder directly in your shell — the pre-app path. No pill, no countdown, nobody watching. It exists for contexts with no GUI session to show a pill in, and it wants the TCC grants on your terminal rather than on the app. In that mode the CLI prints `[windowclip] recorder PID: <pid>`; `kill -TERM <pid>` stops it cleanly. Listen for the **Tink** sound — that's recording start; **Pop** is stop.

#### How the CLI talks to the app

A Unix domain socket at `~/Library/Application Support/Windowclip/control.sock`, mode 0600, one JSON request per connection: `ping` / `status` / `start` / `stop` / `cancel`. `start` takes `windowId`, or `displayId` (a number, or `"main"`) for a screen recording. A socket file was chosen over the alternatives on permission grounds — a URL scheme can't answer back, a localhost port can raise the firewall prompt, and Apple Events would add an Automation grant. A socket adds no TCC surface at all.

### 3. The hotkey app (no Claude session needed)

The capture pipeline is solid, but starting a recording used to require a Claude
session — so it didn't get reached for. `app/` is a standalone native front door
onto the *same* recorder. The Claude and CLI flows are untouched.

```bash
pnpm run build:app
ditto "app/build/Windowclip.app" "/Applications/Windowclip.app"
open "/Applications/Windowclip.app"
```

Its permanent home is `/Applications/Windowclip.app`. The bundle carries its
own copy of the recorder and the background art, so it keeps working with no
checkout present — don't point a login item at a build directory.

**Identity is frozen on purpose.** The bundle id `io.digitalpine.windowclip`
is the key macOS files every permission grant under, and the app is signed with
a real Developer ID rather than ad-hoc. Together those give it a designated
requirement that is byte-identical on every rebuild, so Screen Recording and
Microphone grants survive rebuilds instead of resetting. Changing the bundle id
— or going back to ad-hoc signing — makes macOS treat it as a brand-new app and
forget every permission. Don't.

It moved once, on purpose: the 2026-07-30 rename from **Stage Studio**
(`io.digitalpine.stage-studio`) to **Windowclip**. That deliberately forfeited
the old grants — a renamed app is a new app to macOS, and re-walking first-run
was the intent. If you are upgrading from a Stage Studio install, expect to
grant Screen Recording and Microphone again, and to delete
`/Applications/Stage Studio.app` and `~/Library/Application Support/Stage Studio/`
by hand.

The build uses hardened runtime (needed for notarization later), which gates the
microphone behind `com.apple.security.device.audio-input` — hence the
entitlements file applied to both the app and the embedded recorder.

It's an agent app (`LSUIElement`) — no Dock icon, no window until you summon one.
**The menu bar icon.** A click does what `⌥⌘R` does: it starts choosing what to
record, or stops a recording. It starts on the display whose menu bar you clicked,
and nothing lights until the pointer has left the menu bar. Clicking the icon again
puts choosing away. A right-click or control-click opens a short menu: **Settings…**,
**Allow Accessibility…** while that is missing, and **Quit**. On a Mac set up to send
its microphone to another one, the switch for that is there too. VoiceOver's press is
the click, and the menu is the icon's action.

**Settings** has two panes. **Backgrounds** shows yours as pictures, grouped as your
folders are: click one to use it, add more, or open the folder. **Status** says what
macOS allows Windowclip to do, with the button that fixes what's missing, and reveals
the log.

**The last recording** is in the bar that `⌥⌘R` opens, wherever `--output` put it.
Quick takes (`⌘⇧;`) aren't kept there: they are sent as they are saved, and their
videos may be deleted days later. A recording you rename, or move on the same disk, is
followed, and one in the Trash counts as thrown away. The last five are remembered in
`~/Library/Application Support/Windowclip/recents.json`.

**The log** is `~/Library/Logs/Windowclip/windowclip.log` (**Reveal Log** in
Settings, under Status, or `windowclip log`). Each take gets a line naming who started it and
where its output path and background came from (`request`, `saved` or
`default`), then its stop reason, and its measured length and size at save.
Control requests and replies, and the recorder's own stderr, land there too.
It rotates at 2 MB and is mirrored to the unified log under the bundle id.

A take is written beside its output as a hidden `.<name>.partial-<pid>.mp4` and
moved into place only once it is finished, so a cancelled or failed take never
touches a file that was already at that path.

**The flow:**

| Step | What you see |
|------|--------------|
| `⌥⌘R`, or click the menu bar icon | Every display dims except the window under the pointer, which gets a ring. A small bar at the bottom holds your last recording, your backgrounds and a button for the whole screen. A part with nothing to offer isn't there |
| Move the pointer | The light follows it. Over bare desktop or the menu bar, the whole display lights up |
| Click or `↩` | Records what is lit, and brings a window to the front with the keyboard. The click never reaches the app beneath |
| Point at the last recording | It plays above the bar, without sound. A click shows it in Finder. Drag it into any window that takes files, and the file is copied there |
| Point at a background | The window in front, set on that background. A click chooses it for every recording after, and choosing a window goes on. Scroll sideways when there are more than fit |
| `⇥` | Every window spreads out side by side, so one hidden behind others can be picked. `⇥` again puts them back |
| `←→↑↓` | Move from window to window while they are spread out |
| `esc`, right-click, or `⌥⌘R` again | Stops choosing |
| — | The bar shrinks into a pill, which counts down **3 · 2 · 1** and names the app. With Reduce Motion on, the pill takes its place at once |
| — | Same pill flips to recording: red dot, elapsed time, **Stop** |
| Stop / `esc` / `⌥⌘R` | Recorder finalizes, pill shows the recording's first frame and `Saved · <duration>`, fades |
| Click the saved pill | Reveals the recording in Finder, selected and ready to drag |
| Drag from the saved pill | Drops a copy of the file into any window that takes files. The recording stays where it is |

Output lands at `~/Desktop/recording-<timestamp>.mp4`.

The saved pill fades after ~4s, but **hovering it stops the clock**, so the click
target can't disappear while you're reaching for it. Moving off restarts the
timer. It never goes while you are dragging the file: once something takes it the
pill fades, and if nothing does the pill stays for another ~4s.

`esc` cancels at any point. Cancelling the countdown writes nothing at all;
cancelling a recording stops the recorder and deletes the partial file.

**Hidden windows.** The spread shows what each window last drew, with its title
under the one you point at. Those pictures are taken when it opens and dropped when
it closes.

Chrome stops drawing a window about a second after it is covered, so its picture is
from that moment, and it would record as a still. Picking it brings it to the front,
and it is moving again before the countdown ends.

Bringing one exact window forward needs **Accessibility**. Without it Windowclip can
only bring the app forward, and the app puts its own first window on top. If that
covers the one you picked, the take still starts, and a Chrome window records as a
still. The log says which happened, and after the first such take macOS asks for the
permission, once. A take started by Claude or the CLI never moves
your windows, and neither does recording the whole screen.

**Recording the whole screen.** Click the bar's button, or bare desktop. The
countdown, the pill and the stop controls are the same as for a
window. The recording is the display as it is: no background, padding or shadow,
the real cursor, at the display's own aspect ratio, fit within 3840×2160 (the
hardware H.264 encoder refuses 5K). Windowclip's own windows are left out of the
capture, so the pill stays on your screen to stop with but never appears in the
file. The menu bar is drawn by the system, so Windowclip's menu bar icon and
macOS's recording indicator do appear.
`esc` is left alone during a screen recording, so the app you're demoing keeps
it: stop with the pill's **Stop** or `⌥⌘R`, which also cancels the countdown.

#### Which mic (`mics.json`, optional)

With no list, a take records the Mac's default input, whatever macOS made it
(connecting AirPods makes them the default). To use only mics you choose, put
`mics.json` in the app's support folder (`~/Library/Application Support/Windowclip/`),
in order of preference:

```json
{"mics": [
  {"label": "MV7", "name": "Shure MV7", "model": "Shure MV7:14ED:1012", "transport": "usb"},
  {"label": "Lav", "name": "USB MIC/INPUT Adapter", "transport": "usb"}
]}
```

Every take the app records (`⌘⇧;`, `⌥⌘R`, agents) uses the first listed mic
that is connected, and never anything else. `name` is the device's name as
System Settings shows it; `model` and `transport` (`usb`, `bluetooth`, `builtin`,
`virtual`…), when given, must match too. Give each entry a short `label`: the
pill shows it beside the clock, from **Starting…** on, in a slot a few
characters wide. Without a label it shows the device's name, cut short.

When none of the list is connected, a quick take records nothing: the Mac beeps
and the pill says **No mic** and which mics to connect. An `⌥⌘R` or agent take
still records the window, with no sound and **No mic** in the pill. A file that
can't be read counts as no mic connected, and the log says why. The list is read
at every take, so an edit applies to the next one. A quick take carrying another
Mac's voice skips the list. The log's take line says which mic it chose
(`mic=MV7 (Shure MV7)`).

Leave Bluetooth mics off the list. Opening AirPods as a mic switches them from
playback into headset mode, and for the first 1–2 s of a take they deliver
silence (measured on 11 takes), so the start of what you say is lost.

#### Quick record (`⌘⇧;`, off by default)

For talking over your screen: `⌘⇧;` records the whole display under the pointer
at once, with no picker and no countdown, cursor and microphone included. The
pill shows when capture is live (about half a second after the press). `⌘⇧;`
again (or `⌥⌘R`, or the pill's Stop) stops it, and the clipboard gets the file's
path. There is no cancel. Turn it on:

```sh
windowclip quick --on
```

Takes land in a folder per day under your home folder, named after the app:
`~/Windowclip/2026-12-05/recording-2026-12-05-143012.mp4`, with the take's
`.events.jsonl` beside it. `--folder <dir>` puts every take in that one folder
instead (`--prefix talkover-` changes the name), and `--folder default` goes back
to the folder per day. Both apply from the next take.

Add `--command <cmd>` to run `<cmd> <video path>` after each quick take is saved,
through your login shell (`$SHELL -l -c`, so it sees your terminal's PATH), and
copy what it prints instead of the path. The pill says **Transcribing…** while it
runs, then **Pasted** or **Copied**; the clipboard is written once. If the command fails,
times out (5 min) or prints nothing, the clipboard gets the path plus one line
saying why, and the Mac beeps. Quick takes make no other sound. `windowclip quick` prints the settings; the app reads
them at launch (`quick-record.json` in its support folder), so restart it after
turning quick record on or off. Takes from `⌥⌘R`, the CLI and agents never run
the command.

**Auto-paste.** Once the text is on the clipboard, the app pastes it into
whatever app is in front (it posts ⌘V, as dictation apps do) and the pill says
**Pasted**. The text stays on the clipboard. It doesn't paste when the command
failed, when a newer quick take has started, or when Windowclip itself is in
front. Posting a keystroke needs the **Accessibility** permission: the first quick
take that would have pasted without it is copied as usual, then macOS asks, once
("would like to control this computer using accessibility features"); turn
Windowclip on in System Settings › Privacy & Security › Accessibility, and the
next take pastes. Until then **Allow Accessibility…** in the icon's menu asks macOS,
or opens that pane once it has asked. `windowclip quick --no-paste` (`"paste": false`) turns it off from the next
take. The log says for every quick take whether it pasted and why not, and
`windowclip doctor` reports `autoPaste`.

A command that delivers the text somewhere itself can say so, and then the take
is copied but not pasted. Each run gets `WINDOWCLIP_RESULT`, the path of an empty
file; writing `{"delivered": "Assistant"}` there (with exit 0) makes the pill say
**Sent to Assistant** and skips the paste. `{"note": "…"}` adds a line to the log.
Keep the name short: over 12 characters the pill just says **Sent**.

Quick takes are for reading, not for showing, so they are smaller than other
screen takes: the longer side is at most 1920 pixels (a 4K screen laid out at
1920×1080 points records at 1920×1080), asked of ScreenCaptureKit at that size,
with the bitrate scaled to match (12 Mbps target). `windowclip quick --max-side
<px>` changes it, and `--max-side full` records the display's own pixels; it is
the `maxSide` key in `quick-record.json` (`0` or `null` also mean full) and
applies from the next `⌘⇧;`, no restart. Every other take keeps full resolution.
Quick takes also put a keyframe only every 10 seconds instead of about every
second, which makes them about half the size; the rare frame grab costs a little
more. `windowclip quick --codec hevc` (`"codec": "hevc"`) records them in HEVC
instead of H.264 where the Mac encodes HEVC in hardware, and in H.264 where it
doesn't. Window, ⌥⌘R and CLI takes keep H.264 with its usual keyframes.

Each quick take also gets `<video>.events.jsonl` beside it: where the cursor was
(polled 60 times a second, in the video's own pixels), and every click and
scroll, each at its own time on the video's timeline. It never records keys.
The schema is [`docs/windowclip-events.schema.json`](docs/windowclip-events.schema.json).
Clicks and scrolls come from a global mouse monitor (AppKit asks for Accessibility
only to monitor keys), and it never sees clicks on Windowclip's own pill.
`windowclip quick --no-events` (`"events": false`) turns it off, from the next `⌘⇧;`.

The keys are `⌘⇧;` unless `windowclip quick --shortcut <keys>` says otherwise
(`"shortcut"` in `quick-record.json`, e.g. `cmd+;` or `ctrl+opt+k`): modifiers
`cmd`, `ctrl`, `opt`, `shift`, then one key (a–z, 0–9, `; ' , . / [ ] \ - =`, the backtick,
`space`, `f1`–`f20`, named by their US-keyboard position). It needs `cmd`, `ctrl`
or `opt`, except `f13`–`f20`, which can go alone. Ordinary keyboards don't type
those keys and apps don't use them; Stream Deck buttons and macros send them.
`esc` and `⌥⌘R` are refused.

For more than one shortcut, give `--shortcut` once for each (`--shortcut 'cmd+;'
--shortcut f19`), or a list in the file (`"shortcut": ["cmd+;", "f19"]`). Any of
them starts a take, and any of them stops it.

`capslock twice` in that list is Caps Lock pressed twice, quickly (`--shortcut
'capslock twice'`). It is off unless you add it. One press is still Caps Lock. The
two presses must be at most 0.3 seconds apart, and only time tells them from Caps
Lock, one letter, Caps Lock, typed very fast. macOS ignores a very short press that
would turn Caps Lock on, so it may count one press of the two; Windowclip then puts
Caps Lock back as it was. Each double press leaves a line in the
log with the time between the presses, and so does one that was a little too slow.
With no screen on (locked, asleep, or no monitor) and for 5 seconds after one comes
on, it starts nothing, since people tap Caps Lock to wake a screen; it still stops a take.
It needs Accessibility, and never asks for it. Without it, or while an app has secure
input on (as when you type a password), the log and `state.json` say it can't be
heard. The app asks the keyboard for Caps Lock alone, so no other key reaches it. It
hears keyboards connected to this Mac, not one on the far side of a Screen Sharing
window.

The app reads the shortcut at launch. A hand-written value it can't use falls
back to `⌘⇧;`. In a list, only that entry is skipped and the others still work;
a list with no usable entry falls back to `⌘⇧;`. The log, `state.json` and
`windowclip doctor` say why. The log also says when the keys are a system
shortcut, and gives the error when another app holds them. An app that takes its
keys through an event tap can hold them without the registration failing, so free
the keys in that app first.

**On `esc`:** it's a global hotkey, so it's grabbed from every other app while
it's registered — which is why it's registered *only* for the seconds a pill is
on screen and released in every exit path. Outside a session, `esc` is yours.

Both hotkeys use Carbon's `RegisterEventHotKey`, which needs **no Accessibility
permission**. Only auto-paste (below) asks for Accessibility; `capslock twice` uses
it if it's there.

**Verifying a surface without recording anything:**

```bash
APP="app/build/Windowclip.app/Contents/MacOS/Windowclip"

# summon a surface, screenshot it, quit — self-cleaning
"$APP" --debug-show picker --debug-capture /tmp/picker.png
"$APP" --debug-show pill-recording --debug-capture /tmp/pill.png
"$APP" --debug-show pill-countdown --debug-midline   # midline = centering check
"$APP" --debug-show pill-saved --debug-hover         # as if pointed at
"$APP" --debug-reveal                                # exercise the Finder reveal

# the first-run setup window — every permission state, forced
"$APP" --debug-show setup --debug-screen needed   --debug-mic needed
"$APP" --debug-show setup --debug-screen relaunch --debug-mic needed
"$APP" --debug-show setup --debug-screen denied   --debug-mic denied
"$APP" --debug-show setup --debug-screen granted  --debug-mic granted  # the ready state

# the same window driven by REAL permission state, kept in sync while it's up
"$APP" --debug-show setup --debug-live

# the LAUNCH GATE decision itself — shows the window only if something's missing
"$APP" --debug-show gate                        # all granted → shows NOTHING, exits
"$APP" --debug-show gate --debug-screen denied   # → shows the window

# the icon's Settings… entry, clicked for real, and each pane by itself
"$APP" --debug-fire-menu "Settings"
"$APP" --debug-show backgrounds --debug-capture /tmp/backgrounds.png
"$APP" --debug-show status      --debug-capture /tmp/status.png

# what macOS actually reports — reads only, cannot raise a prompt
"$APP" --debug-permissions

# press a row's real button, then quit (request / deep link / relaunch, for real)
"$APP" --debug-show setup --debug-screen needed   --debug-setup-action screen
"$APP" --debug-show setup --debug-mic    denied   --debug-setup-action mic
"$APP" --debug-show setup --debug-screen relaunch --debug-setup-action screen

# judge a translucent panel over something other than the wallpaper
"$APP" --debug-show setup --debug-backdrop white --debug-capture /tmp/on-white.png

# the icon's short menu, opened for real
"$APP" --debug-show menu --debug-capture /tmp/menu.png

# the agent treatment — violet ring + "Claude · " attribution
"$APP" --debug-show pill-countdown --debug-agent --debug-midline
"$APP" --debug-show pill-recording --debug-agent --debug-label "Claude"

# drive the whole session against one window (or display:main), then quit
"$APP" --debug-record "Safari" --debug-record-seconds 5
"$APP" --debug-record "Safari" --debug-record-seconds 3 \
       --debug-record-output /tmp/take.mp4   # somewhere disposable
```

`--debug-screen` / `--debug-mic` **inject** the row states rather than reading TCC,
and that is the point: the alternative — `tccutil reset ScreenCapture
io.digitalpine.windowclip` — revokes the grant the installed app runs on, and
re-granting is a manual chore for a screenshot. The ungranted states are rendered,
never provoked. (`--debug-mic relaunch` is rejected: a mic grant applies to the
running process immediately, so that state cannot exist.)

The buttons, though, are **real** on every one of those paths — an injected state
decides what the window says, not what pressing it does. `--debug-setup-action`
presses one through the window's own handler, because clicking it for real would
need the Accessibility grant, which only auto-paste asks for and no debug run may
assume. Requesting a permission that is already granted is a
no-op, which is what makes the request paths safe to exercise on a machine whose
grants matter: `CGRequestScreenCaptureAccess()` and `AVCaptureDevice.requestAccess`
both return `true` immediately and raise no prompt.

**Verified deep links** (macOS 26, checked by opening them and reading the window
title, not from memory):

| row | URL | lands on |
|---|---|---|
| Screen Recording | `x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture` | "Screen & System Audio Recording" |
| Microphone | `x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone` | "Microphone" |

**Two ways to tell `granted` from `needsRelaunch`, and only one of them works.**
A Screen Recording grant does not apply to a process that was already running when
it arrived, so `granted` means *granted at launch* — `Permissions.snapshotLaunchState()`
reads it once, before any window exists. Read lazily, the answer would flip the
moment the user granted the permission and the relaunch state would never appear,
leaving the window saying "Allowed" over an app that still cannot capture anything.

**Denial is inferred, not reported.** `CGPreflightScreenCaptureAccess()` returns one
Bool; there is no API distinguishing "never asked" from "denied". So a failed request
persists `screenRecordingRequested` in `UserDefaults`, and *no grant + already asked*
is what `denied` means. The flag is only written when a request did **not** yield
access, so a machine that already has the grant never accumulates it.

**When the window appears at all.** Two entry points, and only two:

1. **At launch, only if something is missing.** `showSetupIfIncomplete()` is the whole
   gate; a user with both grants sees nothing, which is the point of an `LSUIElement`
   app. It runs *last* in startup, after the hotkey, status item and control socket,
   so a user who dismisses it without fixing anything still has a working app — and so
   the window can never be the reason the rest of the app didn't come up.
2. **When a recording is asked for without Screen Recording**, by `⌥⌘R` or the menu bar
   icon. A grant can be revoked months later by someone who has forgotten this window
   exists; without a way back the app would just quietly stop working.

Settings › Status shows the same rows at any time.

`--debug-screen` / `--debug-mic` inject into **`Permissions` itself**, not into the
window's model — so a forced state drives the launch gate, the Status pane, the poll and
the window alike. A fixture that only fools the view cannot exercise any of those.
`--debug-show setup` keeps its documented default of `needed` for an unspecified row;
every other surface injects only what was asked for, so an unflagged `--debug-show gate`
reads the real machine and the invisible case is observable.

A capture now reports the **bytes actually written** and fails loudly when nothing was.
It used to print `captured <path>` unconditionally: `screencapture` into a missing
directory fails silently, `try?` swallows the throw, and the harness reported evidence
that did not exist. A verification tool inventing facts about its own work is worse than
no tool.

**Menu shots are backdrop-blind, and `--debug-backdrop` does nothing to them.** The
menu is captured with `screencapture -l<windowid>`, which records the window's own
layer rather than the screen composite, so nothing behind it is ever in the image —
proven, not assumed: the same menu shot over a white backdrop and a dark one came out
byte-identical. Never judge a menu's translucency, vibrancy, or contrast-against-
background from one of these; a flat-looking panel is the capture method talking. The
menu itself is a real `NSMenu` on a real `NSStatusItem`, so its material is whatever
macOS draws. The pill, picker, setup window and gate all use `-R` region capture and
*are* composited, which is why the backdrop flag works on those.

`--debug-backdrop` parks a flat opaque window behind the surface, in-process. It
exists because borrowing another app's window doesn't work: a white Preview window
parked behind the setup panel lost the z-order to the frontmost app between launch
and shot, twice, and the "over white" screenshot came back showing a dark terminal.
Same-app windows order deterministically.

`app/tools/settings-render/run.sh <out-dir>` draws the settings window's panes without
showing it, and `app/tools/picker-render/run.sh <out-dir>` draws choosing.

`app/tools/inkbox` measures where text ink actually sits relative to a row's
midline in a screenshot, so "optically centered" stays a number rather than an
impression. Crop the shot to the capsule band first (`sips -c 76 <width>` — the
pill row is 38pt, and the shadow margin is symmetric, so the crop stays centred),
otherwise it measures whatever desktop is showing above and below the pill.

**Verifying the human override.** The one link that can't be exercised
synthetically is the physical `esc` press: the hotkey is a Carbon grab, and
injecting a keystroke would need the Accessibility grant, which only auto-paste
asks for. So the control surface exposes `escape`, which calls the very
function the key calls — no separate code path, and no waiter of its own, so what
it proves is that overriding an agent's session resolves that agent's pending
`start` as `cancelled`:

```bash
SOCK=~/Library/Application\ Support/Stage\ Studio/control.sock
echo '{"command":"escape"}' | nc -U "$SOCK"
```

#### CLI reference

```
  windowclip [options]        start a recording through the app (default)
  windowclip stop             stop the live recording, print the file
  windowclip cancel           abort and delete the partial file
  windowclip status           what the app is doing, as JSON
  windowclip list-windows     on-screen windows as JSON
  windowclip log [-n N] [-f]  the app's log, last N lines (-f follows)
  windowclip list-displays    connected displays as JSON

  -t, --duration <s>    seconds, or 0 for open-ended (5min cap either way)
  -o, --output <path>   final MP4 path (default ~/Desktop/recording-<time>.mp4)
  -w, --window <pat>    target window pattern (case-insensitive substring)
      --window-id <N>   target specific CGWindowID (`windowclip list-windows`)
  -d, --display <id>    the whole display instead: a displayId or `main`
      --label <name>    who the pill credits (default Claude)
      --source <who>    agent (default) or human — picks the pill's treatment
      --headless        bypass the app: direct recorder spawn, no pill
      --work-dir <p>    intermediate artifacts, headless only (default ./out)
```

#### Picking a window manually

```bash
./cmd/windows/windows list           # all on-screen windows as JSON
./cmd/windows/windows frontmost      # frontmost non-terminal window
./cmd/windows/windows find Slack     # fuzzy match on app/title
./cmd/windows/windows displays       # connected displays
```

---

## Changing the background

Pick one in **Settings…** (right-click the menu bar icon), or in the bar that `⌥⌘R` opens. Every recording after that uses it, whether it was started from the hotkey, the icon, the CLI or an agent, until you pick another. The default is the Big Sur Color Day wallpaper shipped in `assets/big-sur-graphic.jpg`.

Your saved backgrounds are image files in `~/Library/Application Support/Windowclip/Backgrounds/`. Add one with **Add…** in Settings (it copies the file in, to the group you pick), or drop files into the folder from Finder (**Show in Finder**). Each subfolder is a titled group in Settings, for example one folder per brand. Settings leaves a leading code like `1B-` off a name and reads its dashes as spaces; the CLI goes by the file's own name. Delete a file in Finder to remove it.

For a single recording, without changing the saved choice:

```bash
bun run cli --background 1B-morning-tide ...   # a saved name, an id, `default`, or an image path
bun run cli backgrounds                              # what's saved, and which one is current, as JSON
```

The image is scale-to-filled and center-cropped to 1920×1080, so a 16:10 wallpaper loses a strip off its top and bottom. Any JPEG, PNG, HEIC or TIFF works.

`--headless` follows the same order: `--background`, then `RECORDER_BG_IMAGE`, then the saved choice, then the default. `RECORDER_BG_IMAGE` only applies to `--headless`. Set it to `""` there for the recorder's SwiftUI `MeshGradient` fallback (warm peach→mocha).

---

## How it works

The capture pipeline below is the `--headless` topology — the CLI spawning the recorder itself. On the default path the CLI hands the window id to the app over the control socket, and the app owns everything from the countdown to the finalized file; the recorder and its pipeline are identical either way.

```
┌──────────────────┐
│ cmd/windows      │ ── window id ──┐
│ (CGWindowList)   │                │
└──────────────────┘                ▼
                          ┌──────────────────┐
┌──────────────────┐      │ src/cli.ts (Bun) │
│ cmd/clicks       ├JSONL▶│ - detect window  │
│ (CGEventTap)     │      │ - spawn recorder │
└──────────────────┘      │ - mux clicks log │
                          └────────┬─────────┘
                                   │ windowID, durationS, outputPath
                                   ▼
                          ┌──────────────────────────────┐
                          │ cmd/recorder (Swift)         │
                          │                              │
                          │ ScreenCaptureKit             │
                          │   SCContentFilter(window:)   │
                          │   → BGRA with alpha          │
                          │      ↓                       │
                          │ AVCaptureSession mic         │
                          │      ↓                       │
                          │ Core Image (Metal)           │
                          │   background image           │
                          │   + alpha-shaped drop shadow │
                          │   + aspect-fit window        │
                          │      ↓                       │
                          │ AVAssetWriter H.264 + AAC    │
                          └────────────┬─────────────────┘
                                       ▼
                                   output.mp4
```

**One process, hardware-accelerated end to end.** ScreenCaptureKit captures the target window's actual rendered content — not what's on screen. Notifications, occluding windows, the dock, the menubar: none of them appear in the output. Core Image composites each captured frame onto the styled background using the window's native alpha as the shape (so corners curve correctly regardless of the app). AVAssetWriter encodes the composite directly with muxed mic audio. No Remotion, no Chromium, no intermediate files.

---

## Architecture history

The first compositor, built for a zoom-on-click feature, couldn't keep the alpha channel of its source video. The Core Image compositor in `cmd/recorder/` replaced it, and the old one is in the git history.

- **`SHAPE-ui.md`** — design doc on why "Claude as the UI" beat building a SwiftUI app. Saved hours of work.

---

## Known limits

- **Browser windows include browser chrome.** Cropping a Chrome window gets the address bar and tabs too. Future: app-specific chrome stripping.
- **Open-ended recordings have no time cap.** They run until stopped. They stop and save themselves if the app or CLI that started them dies, or if the output volume falls under 2 GB free (`RECORDER_DISK_FLOOR_BYTES` in bytes). Quitting the app mid-take saves the take too.
- **A/V sync drifts over long recordings.** Fine for ≤30s clips. ScreenCaptureKit and AVCaptureSession share the mach clock so it's a slow drift, not a sudden one.
- **No pause.** Stop and re-record covers the same need with less mechanism.
- **SIGKILL on the recorder loses the recording.** It doesn't give AVAssetWriter time to finalize the MP4. Every normal stop path (the pill, `esc`, `⌥⌘R`, `windowclip stop`) traps cleanly; only a hard kill of the app or a `--headless` recorder can lose a take.
- **A stop that arrives after you already stopped by hand reports `not_recording`.** The file is fine — the app finalized it when you hit `esc` — but the CLI's stop response can't tell that apart from "there was never a session". Check `windowclip status` for the saved path.
- **Mac-only, one display per recording, no webcam, no system audio (mic only).**
- **The hotkey app is signed but not notarized yet.** `spctl` rejects it as
  "Unnotarized Developer ID". A locally built copy has no quarantine flag so it
  launches fine; a copy that travels (DMG, download) would be blocked until
  notarization lands.
- **The hotkey app's hotkey is hardcoded to `⌥⌘R`.** No settings UI; if another
  app already owns that combination, registration fails and it says so on stderr.

---

## Repo layout

```
windowclip/
├── .claude/skills/windowclip/ Claude skill for the chat-driven flow
├── app/                       Hotkey recorder — LSUIElement agent app (Swift)
│   ├── Sources/               main, AppDelegate, picker, pill, session, hotkeys,
│   │                          ControlServer (the socket the CLI drives)
│   ├── Resources/             Info.plist, entitlements, icon-master.png
│   ├── tools/inkbox/          Measures text ink vs. a row midline in a shot
│   ├── tools/picker-render/   Draws the choosing states to PNGs, offscreen
│   └── build.sh               → build/Windowclip.app (Developer ID signed)
├── assets/                    Default background image
├── cmd/
│   ├── clicks/                CGEventTap mouse capture (Swift)
│   ├── windows/               CGWindowListCopyWindowInfo enumeration (Swift)
│   ├── recorder/              SCK + Core Image + AVAssetWriter pipeline (Swift)
│   └── gradient-preview/      Standalone renderer for background variants (Swift)
├── src/
│   └── cli.ts                 Bun CLI — drives the app; --headless direct-spawns
├── test/                      Test suites; `test/run.sh` runs them all
├── SHAPE-ui.md                Design rationale for Claude-as-UI
└── README.md                  this file
```

---

## License

MIT.

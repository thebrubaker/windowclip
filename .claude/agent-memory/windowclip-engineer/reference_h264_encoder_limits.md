---
name: h264-encoder-limits
description: The real H.264 size limit for Windowclip display takes is the hardware encoder's, and it differs by machine; VideoToolbox silently falls back to a software encoder that drops frames; why ffmpeg's -12903 "refused" misled the plan
metadata:
  type: reference
---

Measured 2026-11-13 with `test/encoder-grid` (VideoToolbox prepare plus `kVTCompressionPropertyKey_UsingHardwareAcceleratedVideoEncoder`, then AVAssetWriter fed 60 frames at a 30 fps pace).

- **AVAssetWriter and VTCompressionSession "accept" every size tried, up to 8192×4320.** Past the hardware limit they quietly use a software H.264 encoder, which can't keep up in real time. On blank buffers (which understate the cost) stella dropped 11 of 60 frames at 4480×2520 and the m3 dropped 22 of 60 at 8192×4320. So `startWriting` succeeding proves nothing; only the hardware flag does.
- **ffmpeg's `h264_videotoolbox` failing with -12903** at 5120×2880 (the user-level engineer note `display-capture-encode-limits.md`) means "no hardware encoder at this size", not "the encoder refuses it". The 36,864-macroblock (level 5.2) theory built on it fits neither machine:
  - m3: hardware up to 4096×4096, software at 4112 on either side;
  - stella (Intel, macOS 26.7.3): hardware at 4096×2320, software at 2304×4096 and 4096×4096.
- `cmd/recorder` now checks the hardware flag at setup and steps down to 3840×2160. Both machines run 3840×2160 in hardware.
- **Re-measure** on a new Mac or a new macOS before trusting a number here. The grid builds for x86_64 and runs over ssh with no TCC.

That user-level engineer note is now partly wrong. Its owner, the generalist `engineer`, should correct it; flag it to the lead rather than editing another agent's memory.

**Bitrate on real screen content (measured 2026-12-01, mini).** The recorder's `AVVideoAverageBitRateKey` is a ceiling in practice, not a rate: Joel's 4K quick take at a 40 Mbps target averaged 18.0 Mbps (a 60 s slice: 16.8). Synthetic frames are near-static and read ~0.2-0.4 Mbps, so they prove dimensions and the configured target only, never real file size. A cheap real-content proxy is `ffmpeg -c:v h264_videotoolbox -realtime 1 -profile:v high -b:v <target>` on a slice of a real take, but calibrate it: the same slice re-encoded at 40M through ffmpeg read 21.3 Mbps, ~27% above what the recorder wrote. At 1920x1080 / 12M the proxy read 7.2 Mbps (so ~5.7 expected).

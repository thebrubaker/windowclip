---
name: synthetic-seam-and-psnr
description: Facts about the recorder's RECORDER_SOURCE=synthetic seam and the PSNR A/A comparison method that later stages lean on (where the barcode is readable, measured floors for synthetic vs real frames, pipelines that lied)
metadata:
  type: reference
---

These come from stages B and C (2026-11-13). The seam's behaviour is in `cmd/recorder/FrameSource.swift` and the suite; what follows is what I learned by using it.

- **The frame barcode is only readable from display takes.** Display takes reach the file 1:1. Window takes are scaled about 0.49× with padding, which blurs the 32 px blocks. Use a display target (`synthetic:1280x720`) for any frame-number check. An ungated take's first frame reads #0. A gated take released 1 s after `armed` reads about #31.
- **Durations of a 2 s synthetic take are never short.** 15 takes read 2.032–2.063 s, so the band is 2.000–2.072 s. A 310 s take on stella came in 1.6 s under wall time (start-up) with about 10 of 9,252 frames missing.
- **The suite is CPU-heavy for its size:** about 300–550% CPU, mostly system time, I guess IOSurface buffers plus VideoToolbox. It's fine for 2 s takes on the m3; put long synthetic runs on stella.
- **PSNR A/A floors differ by source.** Set the floor on the same kind of frames you compare:
  - synthetic window, 2 s: A/A 35.8–39.8 dB; a 0.5% padding change reads 27.4 dB;
  - real static Finder window (m3, cmux's grant): A/A 49.6–49.8 dB; the same padding control reads 20.9 dB.

  ScreenCaptureKit sends a static window only when it changes, so real takes hold 37–61 frames. Compare averages with ffmpeg's `psnr` filter against one reference take, and give each comparison a deliberately changed build as its control.
- **Pipelines that lied:** a `framemd5 | awk | md5` "per-run hash" printed the same value for takes whose PSNR differed (wrong awk field), so I threw it out. In zsh, `PIPESTATUS` printed nothing, and `$G` holding a git command didn't word-split.

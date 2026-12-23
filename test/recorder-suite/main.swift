import AudioToolbox
import AVFoundation
import Foundation
import ScreenCaptureKit

// Drives the real recorder binary on synthetic frames (RECORDER_SOURCE).
//   recorder-suite <recorder binary> <scratch dir>
// Compiled with the tree's cmd/recorder/Sizing.swift for the size math checks.

let recorderPath = CommandLine.arguments[1]
let scratch = CommandLine.arguments[2]
let fm = FileManager.default

var failures = 0
var expectedFailures = 0
var unexpectedPasses = 0

func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("  \(ok ? "PASS" : "FAIL")  \(name): \(detail)")
    if !ok { failures += 1 }
}

/// A stand-in for ScreenCaptureKit's filter on a window, which needs a real window to exist.
final class ScaledFilter: SCContentFilter {
    private let scale: Float
    init(scale: Float) { self.scale = scale; super.init() }
    override var pointPixelScale: Float { scale }
}

/// A case that is known to fail until a later stage fixes it. It still runs, so
/// the fix shows up as XPASS and the mark has to be removed.
func knownFailure(_ name: String, until: String, _ ok: Bool, _ detail: String) {
    if ok {
        print("  XPASS \(name): \(detail) (marked failing until \(until); remove the mark)")
        unexpectedPasses += 1
    } else {
        print("  XFAIL \(name): \(detail) (known, until \(until))")
        expectedFailures += 1
    }
}

final class Take {
    let process = Process()
    let dir: String
    let output: String
    private let lock = NSLock()
    private var out = ""
    private var err = ""

    let viaParent: Bool

    init(_ name: String, target: String = "1", duration: Double, source: String = "synthetic",
         handshake: Bool = false, existing: Data? = nil, output: String? = nil, env extra: [String: String] = [:],
         viaParent: Bool = false, input: Bool = false) throws {
        dir = "\(scratch)/\(name)"
        try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
        self.output = output ?? "\(dir)/take.mp4"
        self.viaParent = viaParent
        if let existing { fm.createFile(atPath: self.output, contents: existing) }
        if viaParent {
            process.executableURL = URL(fileURLWithPath: "/bin/bash")
            // The recorder writes into a FIFO that only `cat` reads, as it writes
            // into pipes that only the app reads; killing both leaves it no reader.
            let fifo = "\(dir)/output.fifo"
            mkfifo(fifo, 0o600)
            process.arguments = ["-c", "cat \"$1\" >/dev/null & r=$!; \"$0\" \"${@:2}\" >\"$1\" 2>&1 & echo child:$! reader:$r; wait",
                                 recorderPath, fifo, target, String(duration), self.output]
        } else {
            process.executableURL = URL(fileURLWithPath: recorderPath)
            process.arguments = [target, String(duration), self.output]
        }
        var env = ProcessInfo.processInfo.environment
        env["RECORDER_NO_AUDIO"] = "1"
        env["RECORDER_SOURCE"] = source
        env["RECORDER_HANDSHAKE"] = handshake ? "1" : nil
        env["RECORDER_BG_IMAGE"] = nil
        env["RECORDER_DISK_FLOOR_BYTES"] = nil
        env.merge(extra) { $1 }
        process.environment = env
        let stdout = Pipe(), stderr = Pipe()
        if input {
            let pipe = Pipe()
            process.standardInput = pipe
            stdin = pipe.fileHandleForWriting
            _ = fcntl(pipe.fileHandleForWriting.fileDescriptor, F_SETNOSIGPIPE, 1)
        }
        process.standardOutput = stdout
        process.standardError = stderr
        // An empty read is end of file; a handler left installed then fires
        // forever and spins a core per finished take.
        stdout.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            let s = String(decoding: data, as: UTF8.self)
            self?.lock.withLock { self?.out += s }
        }
        stderr.fileHandleForReading.readabilityHandler = { [weak self] h in
            let data = h.availableData
            if data.isEmpty { h.readabilityHandler = nil; return }
            let s = String(decoding: data, as: UTF8.self)
            self?.lock.withLock { self?.err += s }
        }
        try process.run()
    }

    private(set) var stdin: FileHandle?
    /// One line on the recorder's stdin, as the app's EventForwarder writes it.
    func send(_ line: String) {
        guard let fd = stdin?.fileDescriptor else { return }
        let data = Data((line + "\n").utf8)
        data.withUnsafeBytes { _ = write(fd, $0.baseAddress, $0.count) }
    }

    var stdout: String { lock.withLock { out } }
    var stderr: String { lock.withLock { err } }
    /// The recorder's pid, whichever process started it.
    var pid: pid_t {
        guard viaParent else { return process.processIdentifier }
        let line = stdout.split(whereSeparator: { $0 == "\n" || $0 == " " }).first { $0.hasPrefix("child:") }
        return line.flatMap { pid_t($0.dropFirst("child:".count)) } ?? -1
    }
    var parentPID: pid_t { process.processIdentifier }
    var readerPID: pid_t {
        let field = stdout.split(whereSeparator: { $0 == "\n" || $0 == " " }).first { $0.hasPrefix("reader:") }
        return field.flatMap { pid_t($0.dropFirst("reader:".count)) } ?? -1
    }

    /// For a recorder that is no longer our child: wait for it to be gone.
    func waitGone(timeout: Double) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if kill(pid, 0) != 0 && errno == ESRCH { return true }
            Thread.sleep(forTimeInterval: 0.05)
        }
        kill(pid, SIGKILL)
        return false
    }
    var partial: String { "\(dir)/.take.partial-\(pid).mp4" }

    func waitForLine(_ line: String, timeout: Double) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if stdout.split(separator: "\n").contains(Substring(line)) { return true }
            Thread.sleep(forTimeInterval: 0.02)
        }
        return false
    }

    func signal(_ sig: Int32) { kill(pid, sig) }

    /// Exit status, or a signal as 128+n; nil if it had to be killed.
    func finish(timeout: Double) -> Int32? {
        let deadline = Date().addingTimeInterval(timeout)
        while process.isRunning && Date() < deadline { Thread.sleep(forTimeInterval: 0.02) }
        if process.isRunning {
            kill(pid, SIGKILL)
            process.waitUntilExit()
            return nil
        }
        Thread.sleep(forTimeInterval: 0.05)
        return process.terminationReason == .uncaughtSignal ? 128 + process.terminationStatus : process.terminationStatus
    }

    func leftovers() -> [String] {
        ((try? fm.contentsOfDirectory(atPath: dir)) ?? []).filter { $0.contains("partial") }
    }
}

func describe(_ status: Int32?) -> String { status.map { "exit \($0)" } ?? "hung, killed" }

/// Seconds of video in the file, from the track's own time range.
func videoDuration(_ path: String) -> Double? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let sem = DispatchSemaphore(value: 0)
    var seconds: Double?
    Task {
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let range = try? await track.load(.timeRange) {
            seconds = range.duration.seconds
        }
        sem.signal()
    }
    sem.wait()
    return seconds
}

/// The synthetic frame number in the file's first frame. Display takes only:
/// their frames reach the file unscaled, so the barcode sits where it was drawn.
func firstFrameIndex(_ path: String) -> Int? {
    let generator = AVAssetImageGenerator(asset: AVURLAsset(url: URL(fileURLWithPath: path)))
    generator.requestedTimeToleranceBefore = .zero
    generator.requestedTimeToleranceAfter = .zero
    let sem = DispatchSemaphore(value: 0)
    var image: CGImage?
    generator.generateCGImageAsynchronously(for: .zero) { img, _, _ in image = img; sem.signal() }
    sem.wait()
    guard let image else { return nil }
    let w = image.width, h = image.height
    var pixels = [UInt8](repeating: 0, count: w * h * 4)
    guard let ctx = CGContext(data: &pixels, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                              space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
    ctx.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
    let block = 32
    var n = 0
    for bit in 0..<16 {
        let x = block * 2 + bit * block + block / 2
        let y = block + block / 2
        let i = (y * w + x) * 4
        n = n << 1 | (Int(pixels[i]) + Int(pixels[i + 1]) + Int(pixels[i + 2]) > 3 * 128 ? 1 : 0)
    }
    return n
}

// A/A on the m3, 15 synthetic 2 s takes (window, display, gated): 2.032-2.063 s,
// 61 frames in 14, 62 in one. Never short of the request; at most two frames over.
func durationOK(_ d: Double) -> Bool { d >= 2.0 && d <= 2.0 + 2.0 / 30 + 0.005 }

func sizeMath() {
    print("size math")
    let any: (Int, Int) -> Bool = { _, _ in true }
    // stella's Intel encoder (grid, 2026-11-13): hardware up to 4096x2320, not 2304x4096.
    let stella: (Int, Int) -> Bool = { w, h in w <= 4096 && h <= 2320 }
    let cases: [((Int, Int), String, (Int, Int) -> Bool, (Int, Int))] = [
        ((1920, 1080), "any", any, (1920, 1080)),
        ((3024, 1964), "any", any, (3024, 1964)),
        ((3840, 2160), "any", any, (3840, 2160)),
        ((5120, 2880), "any", any, (4096, 2304)),
        ((6016, 3384), "any", any, (4096, 2304)),
        ((7680, 2160), "any", any, (4096, 1152)),
        ((2160, 3840), "any", any, (2160, 3840)),
        ((1001, 601), "any", any, (1000, 600)),
        ((5120, 2880), "stella", stella, (4096, 2304)),
        ((2160, 3840), "stella", stella, (1214, 2160)),
        ((5120, 2880), "none", { _, _ in false }, (3840, 2160)),
    ]
    for (input, encoder, accepts, want) in cases {
        let got = displayOutputSize(pixelWidth: input.0, pixelHeight: input.1, hardwareAccepts: accepts)
        check("display \(input.0)x\(input.1) on \(encoder) encoder", got == want, "\(got.width)x\(got.height), want \(want.0)x\(want.1)")
    }
    #if WINDOW_SIZE
    // A window is sized by its own display's scale, whatever this Mac's main display is.
    for (scale, want) in [(Float(1), (1200, 801)), (Float(2), (2400, 1602))] {
        let got = windowCaptureSize(of: ScaledFilter(scale: scale), frame: CGRect(x: 0, y: 0, width: 1200, height: 801))
        check("window 1200x801 pt on a \(scale)x display", got == want, "\(got.width)x\(got.height), want \(want.0)x\(want.1)")
    }
    #endif
    // RECORDER_MAX_SIDE (⌘⇧; quick takes): a smaller box, never a larger picture.
    let capped: [((Int, Int), Int, String, (Int, Int) -> Bool, (Int, Int))] = [
        ((3840, 2160), 1920, "any", any, (1920, 1080)),
        ((2160, 3840), 1920, "any", any, (1080, 1920)),
        ((3024, 1964), 1920, "any", any, (1920, 1246)),
        ((5120, 2880), 1920, "none", { _, _ in false }, (1920, 1080)),
        ((1280, 800), 1920, "any", any, (1280, 800)),
        ((3840, 2160), 8192, "any", any, (3840, 2160)),
        ((5120, 2880), 8192, "any", any, (4096, 2304)),
    ]
    for (input, side, encoder, accepts, want) in capped {
        let got = displayOutputSize(pixelWidth: input.0, pixelHeight: input.1, maxSide: side, hardwareAccepts: accepts)
        check("display \(input.0)x\(input.1) capped at \(side) on \(encoder) encoder", got == want,
              "\(got.width)x\(got.height), want \(want.0)x\(want.1)")
    }
    check("display bitrate is capped", displayBitrate(width: 4096, height: 2304) == DISPLAY_MAX_BITRATE,
          "\(displayBitrate(width: 4096, height: 2304))")
    let hevcAt: (VideoCodec, Int, Int) -> Bool = { codec, w, _ in codec == .h264 || w <= 4096 }
    let picks: [(VideoCodec, Int, (VideoCodec, Int, Int) -> Bool, String, VideoCodec)] = [
        (.h264, 1920, hevcAt, "hardware HEVC", .h264),
        (.hevc, 1920, hevcAt, "hardware HEVC", .hevc),
        (.hevc, 1920, { codec, _, _ in codec == .h264 }, "no hardware HEVC", .h264),
        (.hevc, 5120, hevcAt, "hardware HEVC up to 4096", .h264),
    ]
    for (asked, width, accepts, encoder, want) in picks {
        let got = videoCodec(requested: asked, width: width, height: 1080, hardwareAccepts: accepts)
        check("\(asked) asked at \(width) wide on \(encoder): \(want)", got == want, "\(got)")
    }
    check("1080p display bitrate matches window", displayBitrate(width: 1920, height: 1080) == WINDOW_BITRATE,
          "\(displayBitrate(width: 1920, height: 1080))")
}

func partialRenamed() throws {
    print("window take: partial, then renamed")
    let t = try Take("renamed", duration: 2)
    Thread.sleep(forTimeInterval: 1.2)
    let midPartial = fm.fileExists(atPath: t.partial), midOutput = fm.fileExists(atPath: t.output)
    check("writes to the partial while recording", midPartial && !midOutput,
          "partial \(midPartial ? "present" : "missing"), output \(midOutput ? "present" : "absent")")
    let status = t.finish(timeout: 15)
    check("exits 0", status == 0, describe(status))
    let d = videoDuration(t.output)
    check("partial renamed", d != nil && t.leftovers().isEmpty,
          "output \(d.map { String(format: "%.3f s of video", $0) } ?? "missing or unreadable"), leftovers \(t.leftovers())")
}

func replacesExisting() throws {
    print("window take over an existing file")
    let t = try Take("replace", duration: 1, existing: Data("old take".utf8))
    let status = t.finish(timeout: 15)
    let d = videoDuration(t.output)
    check("a finished take replaces the file", status == 0 && d != nil && t.stderr.contains("replaced the file already there"),
          "\(describe(status)), output \(d.map { String(format: "%.3f s", $0) } ?? "not a video")")
}

func discardLeavesExisting() throws {
    print("discard (SIGUSR2)")
    let sentinel = Data("Joel's earlier take".utf8)
    let t = try Take("discard", duration: 0, existing: sentinel)
    Thread.sleep(forTimeInterval: 1.0)
    let hadPartial = fm.fileExists(atPath: t.partial)
    t.signal(SIGUSR2)
    let status = t.finish(timeout: 15)
    check("discard exits 2", status == 2, describe(status))
    check("discard leaves the existing file alone", fm.contents(atPath: t.output) == sentinel,
          fm.contents(atPath: t.output) == sentinel ? "unchanged" : "CHANGED or deleted")
    check("discard removes its partial", hadPartial && t.leftovers().isEmpty,
          "partial was \(hadPartial ? "there" : "never there"), leftovers \(t.leftovers())")
}

func fixedDuration() throws {
    print("fixed duration, display take")
    let t = try Take("duration", target: "display:main", duration: 2, source: "synthetic:1280x720")
    let status = t.finish(timeout: 15)
    let d = videoDuration(t.output) ?? -1
    check("exits 0", status == 0, describe(status))
    check("2 s take measures 2 s", durationOK(d),
          String(format: "%.3f s (band 2.000-2.072)", d))
    let first = firstFrameIndex(t.output)
    check("ungated take starts at the first frame", first.map { $0 <= 2 } ?? false, "first frame #\(first.map(String.init) ?? "?")")
}

/// Width, height and average bit rate of the file's video track.
func videoTrackFacts(_ path: String) -> (width: Int, height: Int, bitsPerSecond: Double)? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let sem = DispatchSemaphore(value: 0)
    var facts: (Int, Int, Double)?
    Task {
        if let track = try? await asset.loadTracks(withMediaType: .video).first,
           let size = try? await track.load(.naturalSize), let rate = try? await track.load(.estimatedDataRate) {
            facts = (Int(size.width), Int(size.height), Double(rate))
        }
        sem.signal()
    }
    sem.wait()
    return facts
}

func fileBytes(_ path: String) -> Int { ((try? fm.attributesOfItem(atPath: path))?[.size] as? Int) ?? -1 }

func maxSide() throws {
    print("display take with RECORDER_MAX_SIDE")
    let full = try Take("max-side-unset", target: "display:main", duration: 2, source: "synthetic:3840x2160")
    let small = try Take("max-side-1920", target: "display:main", duration: 2, source: "synthetic:3840x2160",
                         env: ["RECORDER_MAX_SIDE": "1920"])
    let fullStatus = full.finish(timeout: 20), smallStatus = small.finish(timeout: 20)
    let f = videoTrackFacts(full.output), q = videoTrackFacts(small.output)
    func facts(_ t: Take, _ facts: (width: Int, height: Int, bitsPerSecond: Double)?) -> String {
        guard let facts else { return "no video track" }
        return String(format: "%dx%d, %.1f Mbps, %d bytes", facts.width, facts.height, facts.bitsPerSecond / 1e6, fileBytes(t.output))
    }
    check("unset: the display's own 3840x2160", fullStatus == 0 && f.map { $0.width == 3840 && $0.height == 2160 } == true,
          facts(full, f))
    check("1920: a 3840x2160 display comes out 1920x1080", smallStatus == 0 && q.map { $0.width == 1920 && $0.height == 1080 } == true,
          facts(small, q))
    check("1920: frames are asked for at 1920x1080, not scaled after", small.stderr.contains("starting capture 1920x1080 → compose 1920x1080"),
          small.stderr.split(separator: "\n").first { $0.contains("starting capture") }.map(String.init) ?? "no start line")
    let first = firstFrameIndex(small.output)
    check("1920: the take still starts at its first frame", first.map { $0 <= 2 } ?? false, "first frame #\(first.map(String.init) ?? "?")")
    let bad = try Take("max-side-bad", target: "display:main", duration: 1, source: "synthetic:3840x2160", env: ["RECORDER_MAX_SIDE": "32"])
    let badStatus = bad.finish(timeout: 10)
    check("a max side under 64 is a usage error", badStatus == 64 && !fm.fileExists(atPath: bad.output), describe(badStatus))
}

/// The video track's codec fourcc and the times of its sync (key) frames, read sample by sample.
func keyframeFacts(_ path: String) -> (codec: String, keyframes: [Double])? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let sem = DispatchSemaphore(value: 0)
    var track: AVAssetTrack?
    var codec = ""
    Task {
        track = try? await asset.loadTracks(withMediaType: .video).first
        if let format = try? await track?.load(.formatDescriptions).first {
            let fourcc = CMFormatDescriptionGetMediaSubType(format).bigEndian
            codec = withUnsafeBytes(of: fourcc) { String(decoding: $0, as: UTF8.self) }
        }
        sem.signal()
    }
    sem.wait()
    guard let track, let reader = try? AVAssetReader(asset: asset) else { return nil }
    let output = AVAssetReaderTrackOutput(track: track, outputSettings: nil)
    reader.add(output)
    guard reader.startReading() else { return nil }
    var keyframes: [Double] = []
    while let sample = output.copyNextSampleBuffer() {
        guard CMSampleBufferGetNumSamples(sample) > 0 else { continue }
        let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[CFString: Any]]
        let notSync = attachments?.first?[kCMSampleAttachmentKey_NotSync] as? Bool ?? false
        if !notSync { keyframes.append(CMSampleBufferGetPresentationTimeStamp(sample).seconds) }
    }
    return (codec, keyframes.sorted())
}

/// Plain takes keep the encoder's own ~1 s keyframes and H.264; RECORDER_CODEC and
/// RECORDER_KEYFRAME_S, which the app sets for quick takes only, change them.
func encoding() throws {
    print("codec and keyframe interval")
    let quick = ["RECORDER_KEYFRAME_S": "10"]
    let plain = try Take("encoding-plain", target: "display:main", duration: 12, source: "synthetic:1280x720")
    let h264 = try Take("encoding-h264-10", target: "display:main", duration: 12, source: "synthetic:1280x720",
                        env: quick.merging(["RECORDER_CODEC": "h264"]) { $1 })
    let hevc = try Take("encoding-hevc-10", target: "display:main", duration: 12, source: "synthetic:1280x720",
                        env: quick.merging(["RECORDER_CODEC": "hevc"]) { $1 })
    let takes = [plain, h264, hevc]
    let status = takes.map { $0.finish(timeout: 30) }
    let facts = takes.map { keyframeFacts($0.output) }
    func gaps(_ k: [Double]) -> [Double] { zip(k.dropFirst(), k).map { $0 - $1 } }
    func summary(_ i: Int) -> String {
        guard let f = facts[i] else { return "\(describe(status[i])), unreadable" }
        return "\(describe(status[i])), \(f.codec), \(f.keyframes.count) keyframes, gaps "
            + gaps(f.keyframes).map { String(format: "%.2f", $0) }.joined(separator: " ")
    }
    let plainName = "plain take: H.264 with the encoder's ~1 s keyframes"
    if let f = facts[0] {
        let g = gaps(f.keyframes)
        check(plainName, status[0] == 0 && f.codec == "avc1" && g.count >= 8 && g.allSatisfy { $0 > 0.5 && $0 < 1.5 }
                && plain.stderr.contains("video h264, keyframe every encoder default"),
              summary(0))
    } else { check(plainName, false, summary(0)) }
    for (i, want) in [(1, "avc1"), (2, "hvc1")] {
        let name = "RECORDER_CODEC=\(want == "hvc1" ? "hevc" : "h264") RECORDER_KEYFRAME_S=10: \(want), keyframes 9-10 s apart"
        guard let f = facts[i] else { check(name, false, summary(i)); continue }
        let fellBack = want == "hvc1" && takes[i].stderr.contains("no hardware HEVC encoder")
        let g = gaps(f.keyframes)
        check(name, status[i] == 0 && f.codec == (fellBack ? "avc1" : want)
                && f.keyframes.first.map { $0 < 0.1 } == true && g.count == 1 && g.allSatisfy { $0 > 9 && $0 <= 10.05 },
              summary(i) + (fellBack ? " (no hardware HEVC here: the H.264 fallback)" : ""))
    }
    for (key, bad) in [("RECORDER_CODEC", "vp9"), ("RECORDER_KEYFRAME_S", "0"), ("RECORDER_KEYFRAME_S", "soon")] {
        let t = try Take("encoding-bad-\(key)-\(bad)", target: "display:main", duration: 1, source: "synthetic:1280x720", env: [key: bad])
        let s = t.finish(timeout: 10)
        check("\(key)=\(bad) is a usage error", s == 64 && !fm.fileExists(atPath: t.output), describe(s))
    }
}

func handshakeAndGate() throws {
    print("handshake and gate")
    let t = try Take("gate", target: "display:main", duration: 2, source: "synthetic:1280x720", handshake: true)
    let armed = t.waitForLine("windowclip:armed", timeout: 10)
    check("reports armed", armed, armed ? "windowclip:armed" : "no armed line: \(t.stdout)")
    Thread.sleep(forTimeInterval: 1.0)
    check("holds the take until go", !t.stdout.contains("windowclip:capturing") && !fm.fileExists(atPath: t.partial),
          t.stdout.contains("windowclip:capturing") ? "capturing before go" : "nothing written yet")
    t.signal(SIGUSR1)
    let capturing = t.waitForLine("windowclip:capturing", timeout: 5)
    check("reports capturing after go", capturing, capturing ? "windowclip:capturing" : "no capturing line")
    let status = t.finish(timeout: 15)
    let d = videoDuration(t.output) ?? -1
    check("gated take exits 0 and measures 2 s", status == 0 && durationOK(d),
          String(format: "%@, %.3f s", describe(status), d))
    let first = firstFrameIndex(t.output)
    check("warm-up frames stay out of the file", first.map { $0 >= 25 } ?? false,
          "first frame #\(first.map(String.init) ?? "?") (1 s of warm-up at 30 fps is #30)")
}

func stopBeforeFirstFrame() throws {
    print("stop before the first frame")
    let t = try Take("early-stop", target: "display:main", duration: 0, source: "synthetic:1280x720", handshake: true)
    _ = t.waitForLine("windowclip:armed", timeout: 10)
    t.signal(SIGTERM)
    let status = t.finish(timeout: 15)
    check("stop before go exits 3 and leaves nothing", status == 3 && t.leftovers().isEmpty && !fm.fileExists(atPath: t.output),
          "\(describe(status)), leftovers \(t.leftovers()), output \(fm.fileExists(atPath: t.output) ? "present" : "absent")")
}

func parentDies() throws {
    print("parent killed")
    let t = try Take("orphan", duration: 0, viaParent: true)
    Thread.sleep(forTimeInterval: 1.5)
    let pid = t.pid
    let reader = t.readerPID
    if reader > 0 { kill(reader, SIGKILL) }
    Thread.sleep(forTimeInterval: 0.2)
    kill(t.parentPID, SIGKILL)
    t.process.waitUntilExit()
    let gone = pid > 0 && reader > 0 && t.waitGone(timeout: 15)
    let d = videoDuration(t.output)
    check("parent SIGKILL: the recorder finalizes and saves", gone && d != nil && t.leftovers().isEmpty,
          "recorder \(pid) \(gone ? "exited" : "still running, killed"), its output reader \(reader > 0 ? "killed" : "MISSING"), output \(d.map { String(format: "%.3f s", $0) } ?? "missing"), leftovers \(t.leftovers())")
}

func diskFloor() throws {
    print("free-disk floor")
    let t = try Take("disk-floor", duration: 0, env: ["RECORDER_DISK_FLOOR_BYTES": "1000000000000000000"])
    let status = t.finish(timeout: 15)
    let d = videoDuration(t.output)
    check("disk floor trips: the take finalizes and saves", status == 0 && d != nil && t.stderr.contains("free-disk floor"),
          "\(describe(status)), output \(d.map { String(format: "%.3f s", $0) } ?? "missing")")
}

func writerFailure() throws {
    print("writer cannot start")
    let dir = "\(scratch)/writer-fails/read-only"
    try fm.createDirectory(atPath: dir, withIntermediateDirectories: true)
    chmod(dir, 0o555)
    defer { chmod(dir, 0o755) }
    let t = try Take("writer-fails", duration: 0, output: "\(dir)/take.mp4")
    let status = t.finish(timeout: 15)
    let lines = t.stderr.components(separatedBy: "startWriting failed").count - 1
    check("a writer that cannot start stops once, with a message", status == 1 && lines == 1,
          "\(describe(status)), \(lines) startWriting line(s), last: \(t.stderr.split(separator: "\n").last ?? "-")")
}

/// RMS of the file's audio track in dBFS, decoded to float, leaving out the first
/// and last 0.1 s; nil when there is no audio track. ExtAudioFile, because an
/// AVAssetReader decoding audio blocked forever with the main thread waiting on it.
func audioRMS(_ path: String) -> Double? {
    var file: ExtAudioFileRef?
    guard ExtAudioFileOpenURL(URL(fileURLWithPath: path) as CFURL, &file) == noErr, let file else { return nil }
    defer { ExtAudioFileDispose(file) }
    var client = AudioStreamBasicDescription(
        mSampleRate: 44100, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
        mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
    guard ExtAudioFileSetProperty(file, kExtAudioFileProperty_ClientDataFormat,
                                  UInt32(MemoryLayout<AudioStreamBasicDescription>.size), &client) == noErr else { return nil }
    var samples: [Float] = []
    var chunk = [Float](repeating: 0, count: 4096)
    while true {
        var frames: UInt32 = 4096
        let status: OSStatus = chunk.withUnsafeMutableBytes { raw in
            var list = AudioBufferList(mNumberBuffers: 1, mBuffers: AudioBuffer(
                mNumberChannels: 1, mDataByteSize: UInt32(raw.count), mData: raw.baseAddress))
            return ExtAudioFileRead(file, &frames, &list)
        }
        guard status == noErr else { return nil }
        if frames == 0 { break }
        samples += chunk[0..<Int(frames)]
    }
    let edge = 4410
    guard samples.count > 4 * edge else { return nil }
    let middle = samples[edge..<(samples.count - edge)]
    let meanSquare = middle.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(middle.count)
    return meanSquare > 0 ? 10 * log10(meanSquare) : -.infinity
}

func levels(_ stdout: String) -> [Double] {
    stdout.split(separator: "\n").compactMap { $0.hasPrefix("windowclip:level ") ? Double($0.dropFirst("windowclip:level ".count)) : nil }
}

func median(_ values: [Double]) -> Double? {
    guard !values.isEmpty else { return nil }
    return values.sorted()[values.count / 2]
}

func lines(_ stdout: String, _ prefix: String) -> [String] {
    stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix(prefix) }
}

/// A gated 2 s display take whose audio is `source`; the suite's default
/// RECORDER_NO_AUDIO=1 stays set, so nothing here can open a microphone.
func gatedAudioTake(_ name: String, audio: String?, seconds: Double = 2) throws -> (Take, Int32?) {
    let t = try Take(name, target: "display:main", duration: seconds, source: "synthetic:640x360", handshake: true,
                     env: audio.map { ["RECORDER_AUDIO_SOURCE": $0] } ?? [:])
    _ = t.waitForLine("windowclip:armed", timeout: 10)
    t.signal(SIGUSR1)
    return (t, t.finish(timeout: seconds + 15))
}

func micMeter() throws {
    print("mic level and mic lines (RECORDER_AUDIO_SOURCE)")
    for want in [-20.0, -40.0] {
        let (t, status) = try gatedAudioTake("tone\(Int(want))", audio: "synthetic:tone:\(Int(want))")
        let meter = levels(t.stdout)
        let m = median(meter)
        let file = audioRMS(t.output)
        let label = String(format: "%.1f", want)
        check("tone \(label): the device line names the synthetic tone, never a microphone",
              lines(t.stdout, "windowclip:mic open") == ["windowclip:mic open synthetic tone \(label) dBFS"]
                  && t.stderr.contains("recorder: mic synthetic tone") && !t.stderr.contains("audio setup failed"),
              lines(t.stdout, "windowclip:mic").joined(separator: " | "))
        check("tone \(label): about 12 level lines a second", meter.count >= 20,
              "\(meter.count) lines over a 2 s take plus warm-up")
        check("tone \(label): the meter reads the tone", m.map { abs($0 - want) <= 0.5 } ?? false,
              "median \(m.map { String(format: "%.2f", $0) } ?? "none"), range \(meter.min().map { String(format: "%.1f", $0) } ?? "-")…\(meter.max().map { String(format: "%.1f", $0) } ?? "-")")
        check("tone \(label): the file's audio track carries the same level", status == 0 && file.map { abs($0 - want) <= 1 } ?? false,
              "\(describe(status)), file RMS \(file.map { String(format: "%.2f", $0) } ?? "no audio track") dBFS")
        check("tone \(label): meter and file agree within 1 dB", m != nil && file != nil && abs(m! - file!) <= 1,
              String(format: "meter %.2f, file %.2f", m ?? .nan, file ?? .nan))
        check("tone \(label): never reported silent", lines(t.stdout, "windowclip:mic silent").isEmpty, "no mic silent line")
    }

    let (quiet, quietStatus) = try gatedAudioTake("silence", audio: "synthetic:silence", seconds: 4)
    let quietLevels = levels(quiet.stdout)
    check("silence: one mic silent line, after 3 s of audio", quietStatus == 0 && lines(quiet.stdout, "windowclip:mic silent").count == 1
              && quiet.stderr.contains("recorder: mic silent"),
          "\(describe(quietStatus)), \(lines(quiet.stdout, "windowclip:mic silent").count) mic silent line(s)")
    let silentAt = quiet.stdout.split(separator: "\n").firstIndex { $0 == "windowclip:mic silent" }
    let levelsBefore = silentAt.map { quiet.stdout.split(separator: "\n")[..<$0].filter { $0.hasPrefix("windowclip:level ") }.count } ?? 0
    // Each synthetic level line covers 4 buffers of 1024 frames at 48 kHz.
    let secondsBefore = Double(levelsBefore * 4 * 1024) / 48_000
    check("silence: not before 3 s of audio", secondsBefore >= 2.9,
          String(format: "%d level lines (%.2f s of audio) came before it", levelsBefore, secondsBefore))
    check("silence: the meter sits on its floor", !quietLevels.isEmpty && quietLevels.allSatisfy { $0 <= -119.9 },
          "\(quietLevels.count) lines, max \(quietLevels.max().map { String($0) } ?? "-")")

    let (none, noneStatus) = try gatedAudioTake("no-audio", audio: nil)
    check("RECORDER_NO_AUDIO: mic none, no level lines, no audio track",
          noneStatus == 0 && lines(none.stdout, "windowclip:mic") == ["windowclip:mic none RECORDER_NO_AUDIO"]
              && levels(none.stdout).isEmpty && audioRMS(none.output) == nil,
          "\(describe(noneStatus)), \(lines(none.stdout, "windowclip:mic").joined(separator: " | ")), \(levels(none.stdout).count) level lines")

    let headless = try Take("tone-headless", target: "display:main", duration: 2, source: "synthetic:640x360",
                            env: ["RECORDER_AUDIO_SOURCE": "synthetic:tone"])
    let headlessStatus = headless.finish(timeout: 15)
    let headlessFile = audioRMS(headless.output)
    check("without the handshake stdout stays empty, and the tone still reaches the file",
          headlessStatus == 0 && headless.stdout.isEmpty && headlessFile.map { abs($0 + 20) <= 1 } ?? false,
          "\(describe(headlessStatus)), \(headless.stdout.count) stdout bytes, file RMS \(headlessFile.map { String(format: "%.2f", $0) } ?? "none")")

    for bad in ["synthetic:tone:5", "synthetic:hum", "mic"] {
        let t = try Take("audio-bad-\(bad.replacingOccurrences(of: ":", with: "-"))", duration: 1, env: ["RECORDER_AUDIO_SOURCE": bad])
        let status = t.finish(timeout: 10)
        check("RECORDER_AUDIO_SOURCE=\(bad) is a usage error", status == 64 && !fm.fileExists(atPath: t.output), describe(status))
    }
}

// RECORDER_SUITE_ONLY=<prefix> runs only the cases whose name starts with it
// (a mutant run that needs only its own cases). A prefix that matches nothing fails.
let only = ProcessInfo.processInfo.environment["RECORDER_SUITE_ONLY"].flatMap { $0.isEmpty ? nil : $0 }
var casesRun = 0
func run(_ name: String, _ test: () throws -> Void) {
    if let only, !name.hasPrefix(only) { return }
    casesRun += 1
    do { try test() } catch { check("case ran", false, "\(error)") }
}

run("sizeMath", sizeMath)
for (name, test) in [("partialRenamed", partialRenamed), ("replacesExisting", replacesExisting),
                     ("discardLeavesExisting", discardLeavesExisting), ("fixedDuration", fixedDuration), ("maxSide", maxSide),
                     ("encoding", encoding), ("handshakeAndGate", handshakeAndGate), ("stopBeforeFirstFrame", stopBeforeFirstFrame),
                     ("parentDies", parentDies), ("diskFloor", diskFloor), ("writerFailure", writerFailure), ("micMeter", micMeter)] {
    run(name, test)
}
if ProcessInfo.processInfo.environment["SUITE_TREE_HAS_EVENTS"] == "1" {
    run("eventsSidecar", eventsSidecar)
    run("eventsLifecycle", eventsLifecycle)
} else {
    print("events sidecar: this tree has no cmd/recorder/Events.swift, skipped")
}
if ProcessInfo.processInfo.environment["SUITE_TREE_HAS_STREAM"] == "1" {
    for (name, test) in [("streamAligned", streamAligned), ("streamLateAndGap", streamLateAndGap), ("streamTail", streamTail),
                         ("streamDrop", streamDrop), ("streamUnreachable", streamUnreachable)] {
        run(name, test)
    }
} else {
    print("stream audio: this tree has no cmd/recorder/Stream.swift, skipped")
}
if let only {
    print("recorder suite: RECORDER_SUITE_ONLY=\(only) ran \(casesRun) case(s)")
    check("RECORDER_SUITE_ONLY matches a case", casesRun > 0, only)
}
print("recorder suite: \(failures) failing, \(expectedFailures) known failing, \(unexpectedPasses) unexpectedly passing")
exit(failures == 0 && unexpectedPasses == 0 ? 0 : 1)

import AudioToolbox
import AVFoundation
import Foundation

// RECORDER_AUDIO_SOURCE=stream:<socket>: the suite plays the app's part. It
// listens on a unix socket in scratch and sends voice packets stamped on the
// host clock (the clock the synthetic frames use), late and out of rhythm as a
// network would deliver them, with tone bursts at known times. The file must
// carry each burst at its own time from the take's first frame.

func hostSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

final class VoiceFeed {
    let path: String
    private let listener: Int32
    private var peer: Int32 = -1
    private let accepted = DispatchSemaphore(value: 0)

    init(_ path: String) {
        self.path = path
        listener = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        _ = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(listener, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        listen(listener, 1)
        Thread { [self] in
            peer = accept(listener, nil, nil)
            var on: Int32 = 1
            setsockopt(peer, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            accepted.signal()
        }.start()
    }

    func waitConnected(timeout: Double) -> Bool { accepted.wait(timeout: .now() + timeout) == .success }

    func frame(_ type: Character, _ payload: [UInt8]) {
        let n = UInt32(payload.count)
        var bytes: [UInt8] = [UInt8(type.asciiValue!), UInt8(n & 0xff), UInt8(n >> 8 & 0xff), UInt8(n >> 16 & 0xff), UInt8(n >> 24)]
        bytes += payload
        _ = bytes.withUnsafeBytes { write(peer, $0.baseAddress, $0.count) }
    }

    func hello(_ name: String) { frame("H", Array(name.utf8)) }

    /// 10 ms packets from `from` to `to` (host seconds): a -9 dBFS 1 kHz sine inside
    /// `bursts`, silence elsewhere, nothing at all inside `pause`. Each is sent once
    /// it is complete plus `latency` and up to `jitter` more, in order, as TCP would.
    func play(from: Double, to: Double, bursts: [(Double, Double)], pause: (Double, Double)? = nil,
              latency: Double, jitter: Double, rate: UInt32 = 48_000) {
        let n = 480
        var pts = from
        var lastSend = 0.0
        var phase = 0.0
        while pts < to {
            defer { pts += Double(n) / 48_000 }
            if let pause, pts >= pause.0, pts < pause.1 { continue }
            let sendAt = max(lastSend, pts + Double(n) / 48_000 + latency + Double.random(in: 0...jitter))
            lastSend = sendAt
            while hostSeconds() < sendAt { usleep(1_000) }
            var payload = [UInt8]()
            let ns = Int64(pts * 1e9)
            for i in 0..<8 { payload.append(UInt8(truncatingIfNeeded: ns >> (8 * i))) }
            for i in 0..<4 { payload.append(UInt8(truncatingIfNeeded: rate >> (8 * i))) }
            for i in 0..<n {
                let t = pts + Double(i) / 48_000
                let on = bursts.contains { t >= $0.0 && t < $0.1 }
                phase += 2 * .pi * 1000 / 48_000
                let v = on ? Int16(0.5 * sin(phase) * 32767) : 0
                payload.append(UInt8(truncatingIfNeeded: v))
                payload.append(UInt8(truncatingIfNeeded: v >> 8))
            }
            frame("A", payload)
        }
    }

    func hangUp() { close(peer) }
    deinit { close(listener); unlink(path) }
}

/// The file's audio, decoded to 44.1 kHz mono float.
func audioSamples(_ path: String) -> [Float]? {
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
    return samples
}

/// Loud stretches in the file's audio, in seconds from its start: above 0.05 of
/// full scale, split where it stays quiet for 50 ms.
func loudStretches(_ samples: [Float]) -> [(Double, Double)] {
    var out: [(Double, Double)] = []
    var start: Int?
    var lastLoud = -1_000_000
    for (i, s) in samples.enumerated() where abs(s) > 0.05 {
        if start == nil || i - lastLoud > 2205 {
            if let start { out.append((Double(start) / 44100, Double(lastLoud) / 44100)) }
            start = i
        }
        lastLoud = i
    }
    if let start { out.append((Double(start) / 44100, Double(lastLoud) / 44100)) }
    return out
}

func trackRange(_ path: String, _ type: AVMediaType) -> (start: Double, duration: Double)? {
    let asset = AVURLAsset(url: URL(fileURLWithPath: path))
    let sem = DispatchSemaphore(value: 0)
    var found: (Double, Double)?
    Task {
        if let track = try? await asset.loadTracks(withMediaType: type).first,
           let range = try? await track.load(.timeRange) { found = (range.start.seconds, range.duration.seconds) }
        sem.signal()
    }
    sem.wait()
    return found
}

/// The take's first frame on the host clock, as the recorder reports it.
func streamSessionStart(_ t: Take, timeout: Double) -> Double? {
    let deadline = Date().addingTimeInterval(timeout)
    while Date() < deadline {
        if let line = t.stderr.split(separator: "\n").first(where: { $0.contains("stream: the take starts at host ") }),
           let value = line.split(separator: " ").dropLast().last.flatMap({ Double($0) }) {
            return value
        }
        Thread.sleep(forTimeInterval: 0.005)
    }
    return nil
}

/// How far a burst may land from its time. Calibrated on the mini, 2026-12-15: see the report.
let streamTolerance = 0.015

func describeStretches(_ s: [(Double, Double)]) -> String {
    s.isEmpty ? "no loud audio" : s.map { String(format: "%.3f-%.3f", $0.0, $0.1) }.joined(separator: ", ")
}

func streamTake(_ name: String, seconds: Double, socket: String? = nil) throws -> (Take, VoiceFeed?) {
    let path = socket ?? "\(scratch)/\(name).sock"
    let feed = socket == nil ? VoiceFeed(path) : nil
    let t = try Take(name, target: "display:main", duration: seconds, source: "synthetic:640x360", handshake: true,
                     env: ["RECORDER_AUDIO_SOURCE": "stream:\(path)"])
    return (t, feed)
}

/// Audio and video start together (within 1 ms) and run as long as each other (within 50 ms).
func durationsAgree(_ path: String) -> (Bool, String) {
    let v = trackRange(path, .video), a = trackRange(path, .audio)
    guard let v, let a else { return (false, "video \(v.map { "\($0)" } ?? "none"), audio \(a.map { "\($0)" } ?? "none")") }
    return (abs(a.start - v.start) <= 0.001 && abs(a.duration - v.duration) <= 0.05,
            String(format: "video %.4f s from %.4f, audio %.4f s from %.4f", v.duration, v.start, a.duration, a.start))
}

func streamAligned() throws {
    print("stream: voice from another machine (RECORDER_AUDIO_SOURCE=stream)")
    let (t, feedOrNil) = try streamTake("stream-aligned", seconds: 3)
    guard let feed = feedOrNil, feed.waitConnected(timeout: 10) else { return check("stream: the recorder connects", false, t.stderr) }
    feed.hello("MacBook Air Microphone (test)")
    _ = t.waitForLine("windowclip:armed", timeout: 10)
    t.signal(SIGUSR1)
    guard let s = streamSessionStart(t, timeout: 5) else { return check("stream: the take's start is reported", false, t.stderr) }
    feed.play(from: s, to: s + 3.6, bursts: [(s + 1.0, s + 1.3), (s + 2.0, s + 2.3)], latency: 0.08, jitter: 0.06)
    let status = t.finish(timeout: 15)
    check("stream: exits 0, the mic line names the sender",
          status == 0 && lines(t.stdout, "windowclip:mic open") == ["windowclip:mic open MacBook Air Microphone (test)"],
          "\(describe(status)), \(lines(t.stdout, "windowclip:mic").joined(separator: " | "))")
    check("stream: level lines while voice arrives", levels(t.stdout).count >= 20, "\(levels(t.stdout).count) level lines")
    let found = audioSamples(t.output).map(loudStretches) ?? []
    let want = [1.0, 2.0]
    check("stream: bursts land at their own times (±\(Int(streamTolerance * 1000)) ms), 80-140 ms late on the wire",
          found.count == 2 && zip(found, want).allSatisfy { abs($0.0 - $1) <= streamTolerance },
          "want 1.000, 2.000; got \(describeStretches(found))")
    let (agree, detail) = durationsAgree(t.output)
    check("stream: the audio track runs as long as the video", agree, detail)
    check("stream: nothing reported lost", lines(t.stdout, "windowclip:mic lost").isEmpty, lines(t.stdout, "windowclip:mic lost").joined())
}

func streamLateAndGap() throws {
    print("stream: a late start and a gap")
    let (t, feedOrNil) = try streamTake("stream-gap", seconds: 3)
    guard let feed = feedOrNil, feed.waitConnected(timeout: 10) else { return check("stream: the recorder connects", false, t.stderr) }
    _ = t.waitForLine("windowclip:armed", timeout: 10)
    t.signal(SIGUSR1)
    guard let s = streamSessionStart(t, timeout: 5) else { return check("stream: the take's start is reported", false, t.stderr) }
    feed.hello("late sender")
    while hostSeconds() < s + 0.7 { usleep(5_000) }
    feed.play(from: s + 0.7, to: s + 3.6, bursts: [(s + 0.9, s + 1.1), (s + 2.2, s + 2.4)], pause: (s + 1.2, s + 1.8),
              latency: 0.05, jitter: 0.03)
    let status = t.finish(timeout: 15)
    let found = audioSamples(t.output).map(loudStretches) ?? []
    let want = [0.9, 2.2]
    check("stream: voice starting 0.7 s late, then gone for 0.6 s, still lands at its own times",
          status == 0 && found.count == 2 && zip(found, want).allSatisfy { abs($0.0 - $1) <= streamTolerance },
          "\(describe(status)); want 0.900, 2.200; got \(describeStretches(found))")
    let (agree, detail) = durationsAgree(t.output)
    check("stream: the late start and the gap are silence, not shortened", agree, detail)
}

func streamTail() throws {
    print("stream: words just before the stop")
    let (t, feedOrNil) = try streamTake("stream-tail", seconds: 2)
    guard let feed = feedOrNil, feed.waitConnected(timeout: 10) else { return check("stream: the recorder connects", false, t.stderr) }
    feed.hello("tail sender")
    _ = t.waitForLine("windowclip:armed", timeout: 10)
    t.signal(SIGUSR1)
    guard let s = streamSessionStart(t, timeout: 5) else { return check("stream: the take's start is reported", false, t.stderr) }
    feed.play(from: s, to: s + 2.6, bursts: [(s + 1.6, s + 2.6)], latency: 0.2, jitter: 0.02)
    let status = t.finish(timeout: 15)
    let found = audioSamples(t.output).map(loudStretches) ?? []
    let covers = found.contains { $0.0 <= 1.6 + streamTolerance && $0.1 >= 1.95 }
    check("stream: voice 200 ms late on the wire still reaches the file's last frames",
          status == 0 && covers, "\(describe(status)); want loud from 1.600 to past 1.950; got \(describeStretches(found))")
}

func streamDrop() throws {
    print("stream: the sender goes away mid-take")
    let (t, feedOrNil) = try streamTake("stream-drop", seconds: 3)
    guard let feed = feedOrNil, feed.waitConnected(timeout: 10) else { return check("stream: the recorder connects", false, t.stderr) }
    feed.hello("dropping sender")
    _ = t.waitForLine("windowclip:armed", timeout: 10)
    t.signal(SIGUSR1)
    guard let s = streamSessionStart(t, timeout: 5) else { return check("stream: the take's start is reported", false, t.stderr) }
    feed.play(from: s, to: s + 1.0, bursts: [(s + 0.5, s + 0.7)], latency: 0.05, jitter: 0.02)
    feed.hangUp()
    let status = t.finish(timeout: 15)
    let found = audioSamples(t.output).map(loudStretches) ?? []
    check("stream: one mic lost line, and the take is saved",
          status == 0 && lines(t.stdout, "windowclip:mic lost") == ["windowclip:mic lost stream ended"],
          "\(describe(status)), \(lines(t.stdout, "windowclip:mic lost").joined(separator: " | "))")
    check("stream: what came before the drop is kept", found.count == 1 && abs(found[0].0 - 0.5) <= streamTolerance,
          "want 0.500; got \(describeStretches(found))")
    let (agree, detail) = durationsAgree(t.output)
    check("stream: after the drop the track is silence to the end", agree, detail)
}

func streamUnreachable() throws {
    print("stream: nothing at the socket")
    let (t, _) = try streamTake("stream-none", seconds: 2, socket: "\(scratch)/nobody.sock")
    _ = t.waitForLine("windowclip:armed", timeout: 10)
    t.signal(SIGUSR1)
    let status = t.finish(timeout: 15)
    let mic = lines(t.stdout, "windowclip:mic")
    check("stream: mic none, and the take is saved with a silent track",
          status == 0 && mic.count == 1 && mic[0].hasPrefix("windowclip:mic none stream ") && mic[0].contains("unreachable")
              && (audioSamples(t.output).map(loudStretches)?.isEmpty ?? false),
          "\(describe(status)), \(mic.joined(separator: " | "))")
    let (agree, detail) = durationsAgree(t.output)
    check("stream: the silent track runs as long as the video", agree, detail)

    let bad = try Take("stream-bad", duration: 1, env: ["RECORDER_AUDIO_SOURCE": "stream:"])
    let badStatus = bad.finish(timeout: 10)
    check("RECORDER_AUDIO_SOURCE=stream: with no path is a usage error", badStatus == 64 && !fm.fileExists(atPath: bad.output),
          describe(badStatus))
}

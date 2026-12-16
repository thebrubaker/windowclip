import AudioToolbox
import AVFoundation
import Foundation

// Reading a take's audio back, for the recorder suite's stream cases and the
// remote-voice loopback rig: onsets of loud stretches, track ranges, the host clock.

func hostSeconds() -> Double { CMClockGetTime(CMClockGetHostTimeClock()).seconds }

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

func describeStretches(_ s: [(Double, Double)]) -> String {
    s.isEmpty ? "no loud audio" : s.map { String(format: "%.3f-%.3f", $0.0, $0.1) }.joined(separator: ", ")
}

/// Audio and video start together (within 1 ms) and run as long as each other (within 50 ms).
func durationsAgree(_ path: String) -> (Bool, String) {
    let v = trackRange(path, .video), a = trackRange(path, .audio)
    guard let v, let a else { return (false, "video \(v.map { "\($0)" } ?? "none"), audio \(a.map { "\($0)" } ?? "none")") }
    return (abs(a.start - v.start) <= 0.001 && abs(a.duration - v.duration) <= 0.05,
            String(format: "video %.4f s from %.4f, audio %.4f s from %.4f", v.duration, v.start, a.duration, a.start))
}


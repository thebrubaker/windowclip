import AVFoundation
import CoreMedia
import Foundation

/// Where the take's audio comes from: the default microphone, or a generated
/// test input that never opens a device (`RECORDER_AUDIO_SOURCE`).
enum AudioSourceChoice: Equatable {
    case microphone
    /// A 440 Hz sine whose RMS is `dBFS`, or digital silence when nil.
    case synthetic(dBFS: Float?)
    /// Another machine's voice, relayed by the app over this unix socket (`StreamAudioSource`).
    case stream(path: String)

    static let syntheticToneDefault: Float = -20

    /// Nil for an unusable value; the caller exits 64.
    static func parse(_ raw: String?) -> AudioSourceChoice? {
        guard let raw, !raw.isEmpty else { return .microphone }
        if raw.hasPrefix("stream:") {
            let path = String(raw.dropFirst("stream:".count))
            return path.isEmpty ? nil : .stream(path: path)
        }
        let parts = raw.split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.first == "synthetic", parts.count >= 2 else { return nil }
        switch (parts[1], parts.count) {
        case ("silence", 2):
            return .synthetic(dBFS: nil)
        case ("tone", 2):
            return .synthetic(dBFS: syntheticToneDefault)
        case ("tone", 3):
            guard let level = Float(parts[2]), level <= 0, level >= -100 else { return nil }
            return .synthetic(dBFS: level)
        default:
            return nil
        }
    }

    var deviceName: String {
        switch self {
        case .microphone: return "microphone"
        case let .synthetic(level?): return String(format: "synthetic tone %.1f dBFS", level)
        case .synthetic(nil): return "synthetic silence"
        case let .stream(path): return "stream \(path)"
        }
    }
}

/// Reports how loud the audio reaching the recorder is, from the same buffers
/// the take is written from, so a level shown to the user is proof of what the
/// file gets. Lines go out through `emit` (stdout lifecycle, controller mode
/// only); transitions also go to stderr, so the app's log keeps them.
///
///   level <dBFS>   RMS of the whole buffers that make up at least 1/15 s
///                  (about 12 lines a second), floored at -120
///   mic silent     below -80 dBFS for 3 s of audio (a dead input; a live
///                  room sits near -65 between words)
///   mic sound      back above -80 after `mic silent`
///
/// Called only from the one serial audio queue.
final class MicMeter {
    static let reportEvery: Double = 1.0 / 15
    static let silentBelow: Double = -80
    static let silentAfter: Double = 3
    static let floor: Double = -120

    private let emit: (String) -> Void
    private var sumSquares: Double = 0
    private var samples = 0
    private var windowSeconds: Double = 0
    private var quietSeconds: Double = 0
    private var silent = false
    private var formatReported = false

    init(emit: @escaping (String) -> Void) {
        self.emit = emit
    }

    static func dBFS(meanSquare: Double) -> Double {
        meanSquare > 0 ? max(floor, 10 * log10(meanSquare)) : floor
    }

    func consume(_ sampleBuffer: CMSampleBuffer) {
        guard let pcm = PCMStats(sampleBuffer) else {
            if !formatReported {
                formatReported = true
                writeDiagnostic(Data("recorder: mic level unavailable: \(PCMStats.describeFormat(sampleBuffer))\n".utf8))
            }
            return
        }
        if !formatReported {
            formatReported = true
            writeDiagnostic(Data("recorder: mic format \(pcm.format)\n".utf8))
        }
        guard pcm.count > 0, pcm.seconds > 0 else { return }

        let bufferLevel = Self.dBFS(meanSquare: pcm.sumSquares / Double(pcm.count))
        if bufferLevel < Self.silentBelow {
            quietSeconds += pcm.seconds
            if !silent, quietSeconds >= Self.silentAfter {
                silent = true
                writeDiagnostic(Data("recorder: mic silent: below \(Int(Self.silentBelow)) dBFS for \(Int(Self.silentAfter)) s\n".utf8))
                emit("mic silent")
            }
        } else {
            quietSeconds = 0
            if silent {
                silent = false
                writeDiagnostic(Data("recorder: mic sound again\n".utf8))
                emit("mic sound")
            }
        }

        sumSquares += pcm.sumSquares
        samples += pcm.count
        windowSeconds += pcm.seconds
        if windowSeconds >= Self.reportEvery {
            emit(String(format: "level %.1f", Self.dBFS(meanSquare: sumSquares / Double(samples))))
            sumSquares = 0
            samples = 0
            windowSeconds = 0
        }
    }
}

/// Sum of squares over every sample of one linear PCM buffer, full scale 1.0.
struct PCMStats {
    let sumSquares: Double
    let count: Int
    let seconds: Double
    let format: String

    init?(_ sampleBuffer: CMSampleBuffer) {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee,
              asbd.mFormatID == kAudioFormatLinearPCM,
              asbd.mFormatFlags & kAudioFormatFlagIsBigEndian == 0,
              asbd.mSampleRate > 0 else { return nil }
        let isFloat = asbd.mFormatFlags & kAudioFormatFlagIsFloat != 0
        let bits = Int(asbd.mBitsPerChannel)
        let bytesPerSample: Int
        switch (isFloat, bits) {
        case (true, 32), (false, 32): bytesPerSample = 4
        case (true, 64): bytesPerSample = 8
        case (false, 16): bytesPerSample = 2
        default: return nil
        }
        if !isFloat, asbd.mFormatFlags & kAudioFormatFlagIsSignedInteger == 0 { return nil }

        var needed = 0
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: &needed, bufferListOut: nil, bufferListSize: 0,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil, flags: 0, blockBufferOut: nil
        ) == noErr, needed > 0 else { return nil }
        let raw = UnsafeMutableRawPointer.allocate(byteCount: needed, alignment: 16)
        defer { raw.deallocate() }
        let list = raw.bindMemory(to: AudioBufferList.self, capacity: 1)
        var block: CMBlockBuffer?
        guard CMSampleBufferGetAudioBufferListWithRetainedBlockBuffer(
            sampleBuffer, bufferListSizeNeededOut: nil, bufferListOut: list, bufferListSize: needed,
            blockBufferAllocator: nil, blockBufferMemoryAllocator: nil,
            flags: kCMSampleBufferFlag_AudioBufferList_Assure16ByteAlignment, blockBufferOut: &block
        ) == noErr else { return nil }

        var sum: Double = 0
        var count = 0
        for buffer in UnsafeMutableAudioBufferListPointer(list) {
            guard let data = buffer.mData else { continue }
            let n = Int(buffer.mDataByteSize) / bytesPerSample
            switch (isFloat, bits) {
            case (true, 32):
                let p = data.assumingMemoryBound(to: Float32.self)
                for i in 0..<n { let v = Double(p[i]); sum += v * v }
            case (true, 64):
                let p = data.assumingMemoryBound(to: Float64.self)
                for i in 0..<n { sum += p[i] * p[i] }
            case (false, 16):
                let p = data.assumingMemoryBound(to: Int16.self)
                for i in 0..<n { let v = Double(p[i]) / 32768; sum += v * v }
            default:
                let p = data.assumingMemoryBound(to: Int32.self)
                for i in 0..<n { let v = Double(p[i]) / 2_147_483_648; sum += v * v }
            }
            count += n
        }
        sumSquares = sum
        self.count = count
        seconds = Double(CMSampleBufferGetNumSamples(sampleBuffer)) / asbd.mSampleRate
        format = "\(Int(asbd.mSampleRate)) Hz, \(asbd.mChannelsPerFrame) ch, \(isFloat ? "float" : "int")\(bits)"
    }

    static func describeFormat(_ sampleBuffer: CMSampleBuffer) -> String {
        guard let description = CMSampleBufferGetFormatDescription(sampleBuffer),
              let asbd = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee else { return "no format" }
        return "format \(asbd.mFormatID) flags \(asbd.mFormatFlags) \(asbd.mBitsPerChannel) bits"
    }
}

/// Test input: generated PCM on the host clock, delivered like microphone
/// buffers, so the meter and the file's audio track can be checked without a
/// device, a permission or a sound in the room.
final class SyntheticAudioSource {
    static let sampleRate: Double = 48_000
    static let chunk = 1024
    static let frequency: Double = 440

    private let amplitude: Double
    private let queue: DispatchQueue
    private let deliver: (CMSampleBuffer) -> Void
    private var timer: DispatchSourceTimer?
    private var start: CMTime = .zero
    private var emitted: Int64 = 0
    private var format: CMAudioFormatDescription?

    init(dBFS: Float?, queue: DispatchQueue, deliver: @escaping (CMSampleBuffer) -> Void) throws {
        // A sine's RMS is its amplitude over √2.
        amplitude = dBFS.map { pow(10, Double($0) / 20) * 2.0.squareRoot() } ?? 0
        self.queue = queue
        self.deliver = deliver
        var asbd = AudioStreamBasicDescription(
            mSampleRate: Self.sampleRate, mFormatID: kAudioFormatLinearPCM,
            mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
            mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4,
            mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0
        )
        guard CMAudioFormatDescriptionCreate(
            allocator: kCFAllocatorDefault, asbd: &asbd, layoutSize: 0, layout: nil,
            magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format
        ) == noErr else {
            throw NSError(domain: "recorder", code: 13, userInfo: [NSLocalizedDescriptionKey: "synthetic audio format failed"])
        }
    }

    func startRunning() {
        queue.async { [self] in
            start = CMClockGetTime(CMClockGetHostTimeClock())
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
            timer.setEventHandler { [weak self] in self?.emitDue() }
            self.timer = timer
            timer.resume()
        }
    }

    func stopRunning() {
        queue.sync { timer?.cancel(); timer = nil }
    }

    private func emitDue() {
        let now = CMClockGetTime(CMClockGetHostTimeClock())
        let due = Int64(CMTimeGetSeconds(CMTimeSubtract(now, start)) * Self.sampleRate)
        while due - emitted >= Int64(Self.chunk) {
            guard let buffer = makeBuffer(firstFrame: emitted) else { return }
            emitted += Int64(Self.chunk)
            deliver(buffer)
        }
    }

    private func makeBuffer(firstFrame: Int64) -> CMSampleBuffer? {
        guard let format else { return nil }
        let n = Self.chunk
        var pcm = [Float32](repeating: 0, count: n)
        if amplitude > 0 {
            let step = 2 * Double.pi * Self.frequency / Self.sampleRate
            for i in 0..<n { pcm[i] = Float32(amplitude * sin(step * Double(firstFrame + Int64(i)))) }
        }
        let bytes = n * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block
        ) == noErr, let block else { return nil }
        guard pcm.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }) == noErr else { return nil }
        let pts = CMTimeAdd(start, CMTime(value: firstFrame, timescale: CMTimeScale(Self.sampleRate)))
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: n, presentationTimeStamp: pts, packetDescriptions: nil, sampleBufferOut: &sample
        ) == noErr else { return nil }
        return sample
    }
}

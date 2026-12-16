import AVFoundation
import CoreMedia
import Foundation

/// Voice from another machine, relayed by the app over a local unix socket
/// (`RECORDER_AUDIO_SOURCE=stream:<socket path>`). The recorder connects as a
/// client and reads frames of `type (1 byte) · payload length (UInt32 LE) · payload`:
///
///   H  hello   UTF-8 device name             → windowclip:mic open <name>
///   A  audio   Int64 LE pts (host clock, ns) · UInt32 LE sample rate (48000) ·
///              Int16 LE mono samples
///   L  lost    UTF-8 reason                  → windowclip:mic lost <reason>
///
/// The pts is already on this Mac's host clock, the clock the frames are stamped
/// on. Samples are placed by it on a 48 kHz grid that starts at the take's first
/// frame, and the track is written `hold` behind real time with silence wherever
/// nothing arrived, so a late start, a dropped stretch or a late packet can't
/// shift the words after it. Writing goes through `Recorder.appendStreamAudio`,
/// which is gated by pts, not by arrival: words spoken just before the stop
/// still reach the file after the gate has closed.
final class StreamAudioSource {
    static let sampleRate: Double = 48_000
    static let chunk = 1024
    /// How far behind real time the track is written; a packet later than this is left out.
    static let hold: Double = 0.3
    /// A packet within this many samples (20 ms) of where the last one ended
    /// continues it; further off, it is placed where its pts says.
    static let snap: Int64 = 960
    static let maxPayload = 1 << 20

    private let path: String
    private let queue: DispatchQueue
    private let recorder: Recorder
    private let emit: (String) -> Void
    private var fd: Int32 = -1
    private var timer: DispatchSourceTimer?
    private var format: CMAudioFormatDescription?

    // Touched only on `queue`.
    private var segments: [(start: Int64, samples: [Float32])] = []
    private var nextIndex: Int64?
    private var emitted: Int64?
    private var stopIndex: Int64?
    private var finished = false
    private var lostReported = false
    private var lateSamples = 0
    private var reanchors = 0
    private var badRate = false

    init(path: String, queue: DispatchQueue, recorder: Recorder, emit: @escaping (String) -> Void) throws {
        self.path = path
        self.queue = queue
        self.recorder = recorder
        self.emit = emit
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
            throw NSError(domain: "recorder", code: 14, userInfo: [NSLocalizedDescriptionKey: "stream audio format failed"])
        }
    }

    static func index(of time: CMTime) -> Int64 { Int64((time.seconds * sampleRate).rounded()) }
    static func hostNow() -> CMTime { CMClockGetTime(CMClockGetHostTimeClock()) }

    func startRunning() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(10), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in self?.emitDue() }
        self.timer = timer
        timer.resume()

        let reader = Thread { [self] in readLoop() }
        reader.name = "windowclip.recorder.stream"
        reader.start()
    }

    /// Writes the track up to `stop`, waiting at most `hold` for its last packets.
    func finish(at stop: CMTime) {
        let ready = stop.seconds + Self.hold
        while Self.hostNow().seconds < ready { usleep(10_000) }
        queue.sync {
            timer?.cancel()
            timer = nil
            stopIndex = Self.index(of: stop)
            drain(through: Self.index(of: stop))
            finished = true
            if lateSamples > 0 {
                writeDiagnostic(Data("recorder: stream: \(lateSamples) samples came after the \(Self.hold) s hold and were left out\n".utf8))
            }
            if reanchors > 0 {
                writeDiagnostic(Data("recorder: stream: re-anchored \(reanchors) time(s) on a pts jump\n".utf8))
            }
        }
        if fd >= 0 { shutdown(fd, SHUT_RDWR) }
    }

    // MARK: Reading

    private func readLoop() {
        let socketFD = socket(AF_UNIX, SOCK_STREAM, 0)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: address.sun_path)
        guard socketFD >= 0, path.utf8.count < capacity else {
            return report(none: "stream \(path): cannot open a socket")
        }
        withUnsafeMutableBytes(of: &address.sun_path) { raw in
            raw.copyBytes(from: path.utf8)
            raw[path.utf8.count] = 0
        }
        let connected = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                connect(socketFD, $0, socklen_t(MemoryLayout<sockaddr_un>.size))
            }
        }
        guard connected == 0 else {
            let reason = String(cString: strerror(errno))
            close(socketFD)
            return report(none: "stream \(path) unreachable: \(reason)")
        }
        fd = socketFD
        writeDiagnostic(Data("recorder: stream: connected to \(path)\n".utf8))

        var header = [UInt8](repeating: 0, count: 5)
        while readFully(socketFD, &header, 5) {
            let length = Int(UInt32(header[1]) | UInt32(header[2]) << 8 | UInt32(header[3]) << 16 | UInt32(header[4]) << 24)
            guard length <= Self.maxPayload else {
                lost("stream sent a \(length)-byte frame")
                break
            }
            var payload = [UInt8](repeating: 0, count: length)
            guard readFully(socketFD, &payload, length) else { break }
            switch header[0] {
            case UInt8(ascii: "H"):
                let name = String(decoding: payload, as: UTF8.self)
                writeDiagnostic(Data("recorder: mic \(name) (stream)\n".utf8))
                emit("mic open \(oneLine(name))")
            case UInt8(ascii: "A"):
                receive(payload)
            case UInt8(ascii: "L"):
                lost(String(decoding: payload, as: UTF8.self))
            default:
                writeDiagnostic(Data("recorder: stream: skipped a frame of type \(header[0])\n".utf8))
            }
        }
        lost("stream ended")
        close(socketFD)
    }

    private func readFully(_ fd: Int32, _ buffer: inout [UInt8], _ count: Int) -> Bool {
        var got = 0
        while got < count {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress! + got, count - got) }
            if n <= 0 { return false }
            got += n
        }
        return true
    }

    private func report(none reason: String) {
        writeDiagnostic(Data("recorder: \(reason); the take's audio is silence\n".utf8))
        emit("mic none \(oneLine(reason))")
    }

    private func lost(_ reason: String) {
        queue.async { [self] in
            guard !lostReported, !finished else { return }
            lostReported = true
            writeDiagnostic(Data("recorder: mic lost: \(reason)\n".utf8))
            emit("mic lost \(oneLine(reason))")
        }
    }

    private func receive(_ payload: [UInt8]) {
        guard payload.count >= 12 else { return }
        let ns = payload[0..<8].reversed().reduce(Int64(0)) { $0 << 8 | Int64($1) }
        let rate = payload[8..<12].reversed().reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
        let count = (payload.count - 12) / 2
        var samples = [Float32](repeating: 0, count: count)
        for i in 0..<count {
            let lo = UInt16(payload[12 + 2 * i]), hi = UInt16(payload[13 + 2 * i])
            samples[i] = Float32(Int16(bitPattern: lo | hi << 8)) / 32768
        }
        let pts = CMTime(value: ns, timescale: 1_000_000_000)
        queue.async { [self] in
            guard !finished else { return }
            guard Double(rate) == Self.sampleRate else {
                if !badRate {
                    badRate = true
                    writeDiagnostic(Data("recorder: stream: \(rate) Hz audio left out; it must be 48000\n".utf8))
                }
                return
            }
            if let buffer = makeBuffer(samples[...], at: 0) { recorder.meter?.consume(buffer) }
            place(samples, at: Self.index(of: pts))
        }
    }

    private func place(_ samples: [Float32], at index: Int64) {
        var start = index
        if let next = nextIndex, abs(index - next) <= Self.snap {
            start = next
        } else if nextIndex != nil {
            reanchors += 1
        }
        nextIndex = start + Int64(samples.count)
        if let emitted, start < emitted {
            let skip = Int(min(emitted - start, Int64(samples.count)))
            lateSamples += skip
            if skip == samples.count { return }
            segments.append((emitted, Array(samples[skip...])))
            return
        }
        segments.append((start, samples))
    }

    // MARK: Writing

    /// Once the gate has closed, only `finish` writes, so the track ends with the video.
    private func emitDue() {
        guard recorder.gate.isOpen else { return }
        drain(through: Self.index(of: Self.hostNow()) - Int64(Self.hold * Self.sampleRate))
    }

    private func recorderSessionIndex() -> Int64? {
        if let emitted { return emitted }
        guard let start = recorder.sessionStartTime else { return nil }
        let first = Self.index(of: start)
        emitted = first
        writeDiagnostic(Data(String(format: "recorder: stream: the take starts at host %.6f s\n", start.seconds).utf8))
        return first
    }

    /// Writes whole chunks up to `end` (and the part chunk that ends there, once
    /// the stop is known), silence wherever no samples were placed.
    private func drain(through end: Int64) {
        guard var from = recorderSessionIndex() else { return }
        let limit = min(end, stopIndex ?? end)
        while from < limit {
            let length = Int(min(Int64(Self.chunk), limit - from))
            if length < Self.chunk && stopIndex == nil { break }
            var pcm = [Float32](repeating: 0, count: length)
            for segment in segments {
                let lo = max(segment.start, from), hi = min(segment.start + Int64(segment.samples.count), from + Int64(length))
                guard lo < hi else { continue }
                for i in lo..<hi { pcm[Int(i - from)] = segment.samples[Int(i - segment.start)] }
            }
            if let buffer = makeBuffer(pcm[...], at: from) { recorder.appendStreamAudio(buffer) }
            from += Int64(length)
            emitted = from
        }
        segments.removeAll { $0.start + Int64($0.samples.count) <= from }
    }

    private func makeBuffer(_ pcm: ArraySlice<Float32>, at index: Int64) -> CMSampleBuffer? {
        guard let format, !pcm.isEmpty else { return nil }
        let bytes = pcm.count * 4
        var block: CMBlockBuffer?
        guard CMBlockBufferCreateWithMemoryBlock(
            allocator: kCFAllocatorDefault, memoryBlock: nil, blockLength: bytes, blockAllocator: nil,
            customBlockSource: nil, offsetToData: 0, dataLength: bytes, flags: kCMBlockBufferAssureMemoryNowFlag,
            blockBufferOut: &block
        ) == noErr, let block else { return nil }
        guard pcm.withUnsafeBytes({ CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block, offsetIntoDestination: 0, dataLength: bytes) }) == noErr else { return nil }
        var sample: CMSampleBuffer?
        guard CMAudioSampleBufferCreateReadyWithPacketDescriptions(
            allocator: kCFAllocatorDefault, dataBuffer: block, formatDescription: format,
            sampleCount: pcm.count, presentationTimeStamp: CMTime(value: index, timescale: CMTimeScale(Self.sampleRate)),
            packetDescriptions: nil, sampleBufferOut: &sample
        ) == noErr else { return nil }
        return sample
    }
}

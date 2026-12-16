import AVFoundation
import CoreMedia
import Foundation

// The sending side of remote voice: VoiceSender against a scripted relay on a
// socketpair, VoiceLink against a real VoiceReceiver on 127.0.0.1, and
// MicVoiceCapture's refusals and buffer conversion. A spy stands in for the mic.
//   sender <scratch socket dir>

let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String = "") {
    print("  \(ok ? "PASS" : "FAIL")  \(name)\(detail.isEmpty ? "" : ": \(detail)")")
    if !ok { failures += 1 }
}
func wait(_ seconds: Double, until done: () -> Bool) -> Bool {
    let end = Date().addingTimeInterval(seconds)
    while Date() < end { if done() { return true }; usleep(5_000) }
    return done()
}

final class Locked<T> {
    private let lock = NSLock()
    private var value: T
    init(_ value: T) { self.value = value }
    var get: T { lock.withLock { value } }
    func set(_ v: T) { lock.withLock { value = v } }
    func update(_ body: (inout T) -> Void) { lock.withLock { body(&value) } }
}

final class Notes {
    let lines = Locked<[String]>([])
    func add(_ line: String) { lines.update { $0.append(line) } }
    func count(_ prefix: String) -> Int { lines.get.filter { $0.hasPrefix(prefix) }.count }
}

/// Stands in for the mic: silence in 10 ms packets while running. It keeps the
/// last `deliver` after `stop`, so a test can play a buffer that was in flight.
final class SpyCapture: VoiceCapture {
    private let lock = NSLock()
    private var generation = 0
    private var deliver: ((Int64, [Int16]) -> Void)?
    private var lost: ((String) -> Void)?
    private(set) var starts = 0
    private(set) var stops = 0
    var running: Bool { lock.withLock { generation != 0 } }
    var counts: (starts: Int, stops: Int) { lock.withLock { (starts, stops) } }

    func start(_ deliver: @escaping (Int64, [Int16]) -> Void, lost: @escaping (String) -> Void) {
        let mine = lock.withLock { () -> Int in
            starts += 1
            generation = starts
            self.deliver = deliver
            self.lost = lost
            return starts
        }
        Thread { [self] in
            var t = hostNanos()
            while lock.withLock({ generation == mine }) {
                t += 10_000_000
                while hostNanos() < t { usleep(1_000) }
                deliver(t - 10_000_000, [Int16](repeating: 0, count: 480))
            }
        }.start()
    }
    func stop() { lock.withLock { generation = 0; stops += 1 } }
    func fireLost(_ reason: String) { lock.withLock { lost }?(reason) }
    func deliverLate() { lock.withLock { deliver }?(1, [1, 2, 3]) }
}

/// The relay's end of a socketpair: reads what the sender says, and pings when asked.
final class FakeRelay {
    let fd: Int32
    let messages = Locked<[VoiceMessage]>([])
    let eof = Locked(false)
    let pinging = Locked(false)
    private var seq: UInt32 = 100

    init(fd: Int32) {
        self.fd = fd
        noSigpipe(fd)
        Thread { [self] in
            var parser = VoiceWireParser()
            var buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if n <= 0 { break }
                let got = parser.feed(buffer[0..<n])
                messages.update { $0 += got }
            }
            eof.set(true)
        }.start()
        Thread { [self] in
            while !eof.get {
                if pinging.get { seq &+= 1; send(.ping(seq: seq, t1: hostNanos())) }
                usleep(100_000)
            }
        }.start()
    }
    func send(_ m: VoiceMessage) { writeAll(fd, m.frame) }
    func audioCount() -> Int { messages.get.filter { if case .audio = $0 { return true }; return false }.count }
    func lostReasons() -> [String] { messages.get.compactMap { if case let .lost(r) = $0 { return r }; return nil } }
}

func socketPair() -> (Int32, Int32) {
    var fds: [Int32] = [0, 0]
    precondition(socketpair(AF_UNIX, SOCK_STREAM, 0, &fds) == 0)
    return (fds[0], fds[1])
}

// MARK: - One link: open, close, the cap, the keepalive

print("VoiceSender on one link")
let (relayEnd, senderEnd) = socketPair()
let relay = FakeRelay(fd: relayEnd)
let spy = SpyCapture()
let senderNotes = Notes()
let ended = Locked<String?>(nil)
let sender = VoiceSender(fd: senderEnd, name: "Spy Mac", epoch: { 9 }, capture: spy,
                         limits: .init(keepalive: 0.5, cap: 1_000_000_000), note: senderNotes.add)
sender.start { ended.set($0) }
check("the sender says hello first, with its name and epoch",
      wait(1) { relay.messages.get.first == .hello(version: VoiceWire.version, epoch: 9, name: "Spy Mac") }, "\(relay.messages.get.first.map { "\($0)" } ?? "nothing")")
relay.send(.ping(seq: 1, t1: 55))
check("a ping gets a pong with the epoch", wait(1) {
    relay.messages.get.contains { if case let .pong(1, 55, _, _, 9) = $0 { return true }; return false }
})
relay.pinging.set(true)
check("no open, no mic", !spy.running && spy.counts.starts == 0)

relay.send(.open(take: 1))
check("open: the mic starts", wait(1) { spy.running })
check("and its audio reaches the relay", wait(1) { relay.audioCount() > 5 }, "\(relay.audioCount()) packets")
relay.send(.open(take: 1))
usleep(200_000)
check("a second open of the same take starts nothing more", spy.counts.starts == 1, "\(spy.counts)")
relay.send(.close(take: 1))
check("close: the mic stops", wait(1) { !spy.running } && spy.counts.stops == 1, "\(spy.counts)")
check("and the log says which take and why", wait(1) { senderNotes.count("voice: mic closed for take 1: take 1 closed") == 1 }, "\(senderNotes.lines.get)")

relay.send(.open(take: 2))
check("take 2 opens the mic", wait(1) { spy.running })
check("the cap closes it, with the link still up", wait(2) { !spy.running } && ended.get == nil, "ended: \(ended.get ?? "no")")
check("and tells the relay why, in the copy-editor's words", wait(1) { relay.lostReasons().contains(VoiceCopy.capReached) }, "\(relay.lostReasons())")
let afterCap = spy.counts.starts
relay.send(.open(take: 2))
usleep(300_000)
check("a take that hit the cap can't be opened again", spy.counts.starts == afterCap && !spy.running, "\(spy.counts)")
relay.send(.open(take: 3))
check("the next take can", wait(1) { spy.running } && spy.counts.starts == afterCap + 1, "\(spy.counts)")
spy.fireLost("Probe Mic on Spy Mac stopped")
check("a mic that stops by itself is a lost to the relay", wait(1) { relay.lostReasons().contains("Probe Mic on Spy Mac stopped") }, "\(relay.lostReasons())")
relay.send(.close(take: 3))
check("take 3 closes", wait(1) { !spy.running })

relay.send(.open(take: 4))
check("take 4 opens", wait(1) { spy.running })
relay.pinging.set(false)
check("the relay goes quiet: the mic closes after the keepalive", wait(1.5) { !spy.running })
check("the link ends, and says why", wait(1) { ended.get?.hasPrefix("no keepalive") == true }, ended.get ?? "not ended")
check("and the relay sees the link close", wait(1) { relay.eof.get })

// The sender's fd is closed; the next socket made takes its number. A buffer
// still in flight from the mic must not land in that socket.
let (reusedA, reusedB) = socketPair()
let reused = reusedA == senderEnd ? reusedA : reusedB == senderEnd ? reusedB : -1
let peer = reused == reusedA ? reusedB : reusedA
check("a new socket took the closed link's fd number", reused >= 0, "link fd \(senderEnd), new \(reusedA)/\(reusedB)")
spy.deliverLate()
var probe = [UInt8](repeating: 0, count: 64)
_ = fcntl(peer, F_SETFL, fcntl(peer, F_GETFL) | O_NONBLOCK)
usleep(100_000)
let leaked = read(peer, &probe, probe.count)
check("a late mic buffer writes nothing into it", leaked <= 0, "\(leaked) bytes leaked")
close(reusedA); close(reusedB); close(relayEnd)

// MARK: - The link: the toggle, Screen Sharing, a real receiver

final class StandInRecorder {
    private let fd: Int32
    private let frames = Locked<[(type: UInt8, payload: [UInt8])]>([])
    init?(_ path: String) {
        fd = unixConnect(path)
        guard fd >= 0 else { return nil }
        Thread { [self] in
            var buffer: [UInt8] = []
            var chunk = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = chunk.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
                if n <= 0 { break }
                buffer += chunk[0..<n]
                while buffer.count >= 5 {
                    let length = Int(buffer[1]) | Int(buffer[2]) << 8 | Int(buffer[3]) << 16 | Int(buffer[4]) << 24
                    guard buffer.count >= 5 + length else { break }
                    let frame = (buffer[0], Array(buffer[5..<(5 + length)]))
                    frames.update { $0.append(frame) }
                    buffer.removeFirst(5 + length)
                }
            }
        }.start()
    }
    func count(_ type: Character) -> Int { frames.get.filter { $0.type == type.asciiValue! }.count }
    func texts(_ type: Character) -> [String] { frames.get.filter { $0.type == type.asciiValue! }.map { String(decoding: $0.payload, as: UTF8.self) } }
    func hangUp() { shutdown(fd, SHUT_RDWR); close(fd) }
}

func streamPath(_ d: VoiceReceiver.Decision) -> String? {
    if case let .stream(source, _) = d { return String(source.dropFirst("stream:".count)) }
    return nil
}

print("VoiceLink to a receiver on 127.0.0.1")
let receiverNotes = Notes()
let receiver = VoiceReceiver(config: .init(listen: "127.0.0.1", port: 0, allow: ["127.0.0.1"]), socketDirectory: dir) { receiverNotes.add($0) }
try! receiver.start()
let port = receiver.boundPort
let mic = SpyCapture()
let linkNotes = Notes()
let link = VoiceLink(config: .init(host: "127.0.0.1", port: port), name: "Spy Mac", capture: mic, epoch: { 7 }, note: linkNotes.add)
try! link.start()
usleep(300_000)
check("toggle off, no Screen Sharing: no link tried", link.connects == 0 && !receiver.linked, "\(link.connects) tries")
link.set(enabled: true)
usleep(300_000)
check("toggle on, no Screen Sharing: no link tried", link.connects == 0 && !receiver.linked, "\(link.connects) tries")
link.set(enabled: false)
link.set(screenSharing: true)
usleep(300_000)
check("Screen Sharing, toggle off: no link tried", link.connects == 0 && !receiver.linked, "\(link.connects) tries")
link.set(enabled: true)
check("both: it links", wait(2) { receiver.linked && link.linked })
check("and the log says so", linkNotes.count("voice: linked to 127.0.0.1:\(port)") == 1, "\(linkNotes.lines.get)")
usleep(300_000)
check("linked with no take: the mic stays shut", mic.counts.starts == 0)

let take1 = receiver.beginQuickTake(1)
let recorder1 = streamPath(take1).flatMap(StandInRecorder.init)
check("a quick take on the receiver gets the stream", recorder1 != nil, "\(take1)")
check("the mic opens for it", wait(1) { mic.running })
check("its audio reaches the recorder", wait(2) { (recorder1?.count("A") ?? 0) > 10 }, "\(recorder1?.count("A") ?? 0) packets")
recorder1?.hangUp()
receiver.endQuickTake(1)
check("the take ends: the mic closes", wait(1) { !mic.running })

let take2 = receiver.beginQuickTake(2)
let recorder2 = streamPath(take2).flatMap(StandInRecorder.init)
check("take 2 opens the mic", recorder2 != nil && wait(1) { mic.running })
link.set(screenSharing: false)
check("Screen Sharing quits mid-take: the mic closes", wait(1) { !mic.running })
check("the link drops", wait(1) { !receiver.linked && !link.linked })
check("the recorder hears why, in the copy-editor's words", wait(1) { recorder2?.texts("L") == [VoiceCopy.linkLost("Spy Mac")] }, "\(recorder2?.texts("L") ?? [])")
check("and the log says why it stopped linking", linkNotes.count("voice: not linking: Screen Sharing isn't running") == 1, "\(linkNotes.lines.get)")
recorder2?.hangUp()
receiver.endQuickTake(2)

link.set(screenSharing: true)
check("Screen Sharing back: it links again", wait(2) { receiver.linked })
receiver.stop()
check("the receiver quits: the link ends", wait(2) { !link.linked })
let back = VoiceReceiver(config: .init(listen: "127.0.0.1", port: port, allow: ["127.0.0.1"]), socketDirectory: dir) { _ in }
// The old listener closes on its own thread after stop, so the port may take a moment to free.
check("the port frees for a new receiver", wait(2) { (try? back.start()) != nil })
check("a receiver back on the port: it links again by itself", wait(4) { back.linked && link.linked })
link.set(enabled: false)
check("toggle off: the link drops", wait(1) { !back.linked && !link.linked })
check("and the log says so", linkNotes.count("voice: not linking: the toggle is off") >= 1, "\(linkNotes.lines.get)")
link.stop()
back.stop()

print("where it may link, and how often it retries")
let refusedCalls = Locked(0)
let offNet = VoiceLink(config: .init(host: "192.0.2.1", port: 1), name: "x", capture: SpyCapture(), epoch: { 1 },
                       connector: { _, _, _ in refusedCalls.update { $0 += 1 }; return .failure(.init(reason: "stub")) }) { _ in }
var threw = ""
do { try offNet.start() } catch { threw = error.localizedDescription }
offNet.set(enabled: true)
offNet.set(screenSharing: true)
usleep(300_000)
check("a target off loopback and the tailnet is refused, and never tried",
      threw.contains("loopback or a tailnet address only") && refusedCalls.get == 0, "\(threw); \(refusedCalls.get) tries")
offNet.stop()

let failingCalls = Locked(0)
let retryNotes = Notes()
let failing = VoiceLink(config: .init(host: "127.0.0.1", port: 1), name: "x", capture: SpyCapture(), epoch: { 1 },
                        connector: { _, _, _ in failingCalls.update { $0 += 1 }; return .failure(.init(reason: "Connection refused")) }) { retryNotes.add($0) }
try! failing.start()
failing.set(enabled: true)
failing.set(screenSharing: true)
usleep(2_600_000)
failing.stop()
check("a receiver that isn't there is retried at 0, 1 and 3 s, not in a loop", (2...4).contains(failingCalls.get), "\(failingCalls.get) tries in 2.6 s")
check("and logged once", retryNotes.count("voice: can't link to") == 1, "\(retryNotes.lines.get)")
for (bindable, address) in [(true, "100.100.0.10"), (true, "127.0.0.1"), (false, "192.168.1.94"), (false, "10.0.0.1")] {
    check("\(address) is \(bindable ? "" : "not ")a target", VoiceReceiver.bindable(address) == bindable)
}

// MARK: - The mic: refusals and buffers (MicVoiceCapture is never started here)

print("the mic's refusals")
check("a build that records no mic refuses before anything else",
      MicVoiceCapture.refusal(recordsMicrophone: false, authorization: .authorized, sender: "Spy Mac") == VoiceCopy.devBuild("Spy Mac"))
for status in [AVAuthorizationStatus.notDetermined, .denied, .restricted] {
    check("with permission \(status.rawValue) it refuses and never asks",
          MicVoiceCapture.refusal(recordsMicrophone: true, authorization: status, sender: "Spy Mac") == VoiceCopy.noPermission("Spy Mac"))
}
check("granted, on a build that records the mic, it opens",
      MicVoiceCapture.refusal(recordsMicrophone: true, authorization: .authorized, sender: "Spy Mac") == nil)

print("mic buffers as the wire carries them")
func buffer(rate: Double, bits: UInt32, float: Bool, channels: UInt32 = 1, samples: [Int16], pts: CMTime) -> CMSampleBuffer {
    let bytesPerFrame = bits / 8 * channels
    var asbd = AudioStreamBasicDescription(
        mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
        mFormatFlags: (float ? kAudioFormatFlagIsFloat : kAudioFormatFlagIsSignedInteger) | kAudioFormatFlagIsPacked,
        mBytesPerPacket: bytesPerFrame, mFramesPerPacket: 1, mBytesPerFrame: bytesPerFrame,
        mChannelsPerFrame: channels, mBitsPerChannel: bits, mReserved: 0)
    var format: CMAudioFormatDescription?
    CMAudioFormatDescriptionCreate(allocator: nil, asbd: &asbd, layoutSize: 0, layout: nil, magicCookieSize: 0,
                                   magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
    let frames = samples.count / Int(channels)
    let length = frames * Int(bytesPerFrame)
    var block: CMBlockBuffer?
    CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: length, blockAllocator: nil,
                                       customBlockSource: nil, offsetToData: 0, dataLength: length,
                                       flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
    samples.withUnsafeBytes { _ = CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: min(length, $0.count)) }
    var out: CMSampleBuffer?
    CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!,
                                                         sampleCount: frames, presentationTimeStamp: pts,
                                                         packetDescriptions: nil, sampleBufferOut: &out)
    return out!
}
let pcm: [Int16] = [0, 1, -1, .max, .min, 12345, -12345, 7]
let hostPTS = CMTime(value: 2_963_000_001, timescale: 24_000_000)
switch voicePacket(buffer(rate: 48_000, bits: 16, float: false, samples: pcm, pts: hostPTS)) {
case let .success(packet):
    check("48 kHz mono Int16: the samples as they were", packet.samples == pcm, "\(packet.samples)")
    check("and the pts in host-clock ns", packet.pts == 123_458_333_375, "\(packet.pts)")
case let .failure(error):
    check("48 kHz mono Int16 is taken", false, error.reason)
}
for (what, b) in [("44.1 kHz", buffer(rate: 44_100, bits: 16, float: false, samples: pcm, pts: hostPTS)),
                  ("Float32", buffer(rate: 48_000, bits: 32, float: true, samples: pcm + pcm, pts: hostPTS)),
                  ("stereo", buffer(rate: 48_000, bits: 16, float: false, channels: 2, samples: pcm, pts: hostPTS))] {
    if case let .failure(error) = voicePacket(b) {
        check("\(what) is refused, not sent as noise", true, error.reason)
    } else {
        check("\(what) is refused, not sent as noise", false)
    }
}

print("sender suite: \(failures) failing")
exit(failures == 0 ? 0 : 1)

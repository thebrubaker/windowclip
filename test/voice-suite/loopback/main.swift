import AVFoundation
import Foundation

// Remote voice end to end on this Mac: a fake m3 (a sender on a clock 12345 s
// ahead and 200 ppm fast, with a tone instead of a mic) → a link with LAN-like
// delays → the shipping relay → the real recorder on synthetic frames. Links are
// socketpairs and the recorder's socket is a unix socket in scratch: nothing
// listens on a network. Tone bursts are spoken at known times and must land in
// the file within 15 ms of them.
//   loopback <recorder binary> <scratch dir>

let recorderPath = CommandLine.arguments[1]
let scratch = CommandLine.arguments[2]
let tolerance = 0.015
let ns: Int64 = 1_000_000_000

var failures = 0
func check(_ name: String, _ ok: Bool, _ detail: String) {
    print("  \(ok ? "PASS" : "FAIL")  \(name): \(detail)")
    if !ok { failures += 1 }
}
func f(_ v: Double) -> String { String(format: "%.3f", v) }
func waitUntil(_ host: Int64) { while hostNanos() < host { usleep(500) } }

/// The m3's host clock and epoch as functions of this Mac's host time. A sleep
/// stops the m3's clock for its length and starts a new epoch when it wakes.
final class FakeM3 {
    let origin = hostNanos()
    let offset: Int64 = 12_345 * ns + 678_901_234
    let ppm = 200.0
    private let lock = NSLock()
    private var sleeps: [(from: Int64, to: Int64)] = []

    func addSleep(from: Int64, to: Int64) { lock.withLock { sleeps.append((from, to)) } }
    func asleep(_ real: Int64, margin: Int64 = 0) -> Bool { lock.withLock { sleeps.contains { real >= $0.from - margin && real < $0.to } } }
    func sleepEnd(covering real: Int64) -> Int64? { lock.withLock { sleeps.first { real >= $0.from && real < $0.to }?.to } }

    func clock(at real: Int64) -> Int64 {
        let lost = lock.withLock { sleeps.reduce(Int64(0)) { $0 + max(0, min(real, $1.to) - $1.from) } }
        return real + offset + Int64((Double(real - origin) * ppm * 1e-6).rounded()) - lost
    }
    func epoch(at real: Int64) -> UInt64 { 0xE000 + UInt64(lock.withLock { sleeps.filter { real >= $0.to }.count }) }
}

/// A 1 kHz tone inside `bursts` (this Mac's host time), silence elsewhere, in
/// 10 ms packets from a mic running `micPPM` fast, each delivered 20 ms after it
/// ends and stamped on the m3's clock, plus `lie`. Nothing while the m3 sleeps.
final class ToneCapture: VoiceCapture {
    let m3: FakeM3
    let micPPM: Double
    private let lock = NSLock()
    private var generation = 0
    private var bursts: [(Int64, Int64)] = []
    private var lie: Int64 = 0

    init(m3: FakeM3, micPPM: Double) { self.m3 = m3; self.micPPM = micPPM }
    func set(bursts: [(Int64, Int64)], lie: Int64 = 0) { lock.withLock { self.bursts = bursts; self.lie = lie } }

    func start(_ deliver: @escaping (Int64, [Int16]) -> Void, lost: @escaping (String) -> Void) {
        let mine = lock.withLock { generation += 1; return generation }
        Thread { [self] in
            let step = 1e9 / (48_000 * (1 + micPPM * 1e-6))
            let t0 = hostNanos()
            var k = 0
            var phase = 0.0
            while lock.withLock({ generation == mine }) {
                let start = t0 + Int64(Double(k * 480) * step)
                k += 1
                waitUntil(start + Int64(480 * step) + 20_000_000)
                let (bursts, lie) = lock.withLock { (self.bursts, self.lie) }
                var samples = [Int16](repeating: 0, count: 480)
                for i in 0..<480 {
                    let t = start + Int64(Double(i) * step)
                    phase += 2 * .pi * 1000 / 48_000
                    if bursts.contains(where: { t >= $0.0 && t < $0.1 }) { samples[i] = Int16(0.5 * sin(phase) * 32767) }
                }
                if m3.asleep(start, margin: 100_000_000) { continue }
                deliver(m3.clock(at: start) + lie, samples)
            }
        }.start()
    }
    func stop() { lock.withLock { generation += 1 } }
}

/// The wire between the m3 and the mini: socketpairs with a proxy between them
/// that delays each read, 1-2 ms toward the m3 and 2.5-4.5 ms back, where 40% of
/// reads also queue 5-40 ms (behind audio, as on Wi-Fi). Order is kept. Nothing
/// reaches the m3 while it sleeps.
final class DelayLink {
    let relayEnd: Int32, senderEnd: Int32
    private let a: Int32, b: Int32
    private let m3: FakeM3

    init(m3: FakeM3) {
        self.m3 = m3
        var p = [Int32](repeating: -1, count: 2), q = [Int32](repeating: -1, count: 2)
        socketpair(AF_UNIX, SOCK_STREAM, 0, &p)
        socketpair(AF_UNIX, SOCK_STREAM, 0, &q)
        relayEnd = p[0]; a = p[1]; b = q[0]; senderEnd = q[1]
        noSigpipe(a); noSigpipe(b)
        pump(from: a, to: b, delay: { _ in Double.random(in: 1...2) }, toM3: true)
        pump(from: b, to: a, delay: { _ in Double.random(in: 2.5...4.5) + (Double.random(in: 0..<1) < 0.4 ? Double.random(in: 5...40) : 0) },
             toM3: false)
    }

    private func pump(from: Int32, to: Int32, delay: @escaping (Int) -> Double, toM3: Bool) {
        let lock = NSLock()
        let ready = DispatchSemaphore(value: 0)
        var queue: [(at: Int64, bytes: [UInt8])] = []
        var done = false
        Thread { [m3] in
            var buffer = [UInt8](repeating: 0, count: 16 * 1024)
            var last: Int64 = 0
            while true {
                let n = buffer.withUnsafeMutableBytes { read(from, $0.baseAddress, $0.count) }
                if n <= 0 { break }
                var at = max(last, hostNanos() + Int64(delay(n) * 1e6))
                if toM3, let wake = m3.sleepEnd(covering: at) { at = wake }
                last = at
                lock.withLock { queue.append((at, Array(buffer[0..<n]))) }
                ready.signal()
            }
            lock.withLock { done = true }
            ready.signal()
        }.start()
        Thread {
            while true {
                ready.wait()
                guard let next = lock.withLock({ queue.isEmpty ? nil : queue.removeFirst() }) else {
                    if lock.withLock({ done }) { shutdown(to, SHUT_RDWR); return }
                    continue
                }
                waitUntil(next.at)
                if !writeAll(to, next.bytes) { return }
            }
        }.start()
    }

    /// The link goes down: both sides read the end of the stream.
    func cut() { shutdown(a, SHUT_RDWR); shutdown(b, SHUT_RDWR) }
}

final class Take {
    let process = Process()
    let output: String
    private let lock = NSLock()
    private var out = "", err = ""

    init(_ name: String, seconds: Double, socket: String) throws {
        output = "\(scratch)/\(name).mp4"
        process.executableURL = URL(fileURLWithPath: recorderPath)
        process.arguments = ["display:main", String(seconds), output]
        var env = ProcessInfo.processInfo.environment
        env["RECORDER_NO_AUDIO"] = "1"
        env["RECORDER_SOURCE"] = "synthetic:640x360"
        env["RECORDER_HANDSHAKE"] = "1"
        env["RECORDER_AUDIO_SOURCE"] = "stream:\(socket)"
        env["RECORDER_BG_IMAGE"] = nil
        process.environment = env
        let o = Pipe(), e = Pipe()
        process.standardOutput = o
        process.standardError = e
        for (pipe, isOut) in [(o, true), (e, false)] {
            pipe.fileHandleForReading.readabilityHandler = { [weak self] h in
                let data = h.availableData
                if data.isEmpty { h.readabilityHandler = nil; return }
                let s = String(decoding: data, as: UTF8.self)
                self?.lock.withLock { if isOut { self?.out += s } else { self?.err += s } }
            }
        }
        try process.run()
    }
    var stdout: String { lock.withLock { out } }
    var stderr: String { lock.withLock { err } }
    func lines(_ prefix: String) -> [String] { stdout.split(separator: "\n").map(String.init).filter { $0.hasPrefix(prefix) } }

    func waitFor(_ timeout: Double, _ found: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline { if found() { return true }; usleep(5_000) }
        return false
    }
    /// The take's first frame, on this Mac's host clock (ns).
    func sessionStart() -> Int64? {
        var value: Int64?
        _ = waitFor(5) {
            if let line = stderr.split(separator: "\n").first(where: { $0.contains("stream: the take starts at host ") }),
               let s = line.split(separator: " ").dropLast().last.flatMap({ Double($0) }) { value = Int64((s * 1e9).rounded()) }
            return value != nil
        }
        return value
    }
    func finish(timeout: Double) -> Int32? {
        if waitFor(timeout, { !process.isRunning }) { return process.terminationStatus }
        process.terminate()
        return nil
    }
}

// MARK: The rig

let m3 = FakeM3()
let capture = ToneCapture(m3: m3, micPPM: 300)
let notesLock = NSLock()
var notes: [String] = []
let relay = VoiceRelay(note: { line in notesLock.withLock { notes.append(line) } })
relay.start()
func notesSince(_ n: Int) -> [String] { notesLock.withLock { Array(notes.dropFirst(n)) } }

var link = DelayLink(m3: m3)
func connect() {
    let sender = VoiceSender(fd: link.senderEnd, name: "MacBook Air Microphone (fake m3)",
                             epoch: { m3.epoch(at: hostNanos()) }, clock: { m3.clock(at: hostNanos()) }, capture: capture)
    sender.start()
    relay.attachSender(link.relayEnd)
}
connect()

print("loopback: warming the link for 25 s so the relay can fit the m3's clock rate")
waitUntil(hostNanos() + 25 * ns)
check("the relay is synced and reads the m3's clock rate (200 ppm) within 50 ppm, its first fit",
      relay.isSynced && relay.clockRatePPM.map { abs($0 - 200) < 50 } == true,
      "rate \(relay.clockRatePPM.map(f) ?? "none") ppm")

var takeNumber: UInt64 = 0

/// One take of `seconds`, with bursts at `bursts` seconds from the first frame;
/// `during` runs once the first frame is known. Returns the onset errors (ms).
func remoteTake(_ name: String, seconds: Double, bursts: [Double], length: Double = 0.3, lie: Int64 = 0,
                during: (Int64) -> Void = { _ in }) -> (take: Take, status: Int32?, errors: [Double], found: String, notes: [String])? {
    takeNumber += 1
    let notesBefore = notesLock.withLock { notes.count }
    let socket = "\(scratch)/\(name).sock"
    // From the first packet: a step under 20 ms mid-take is absorbed by the recorder's snap.
    capture.set(bursts: [], lie: lie)
    do {
        try relay.beginTake(socketPath: socket, take: takeNumber)
        let take = try Take(name, seconds: seconds, socket: socket)
        guard take.waitFor(10, { take.lines("windowclip:armed").count == 1 }) else {
            check("\(name): the recorder arms", false, take.stderr); return nil
        }
        kill(take.process.processIdentifier, SIGUSR1)
        guard let s = take.sessionStart() else { check("\(name): the take's start is reported", false, take.stderr); return nil }
        capture.set(bursts: bursts.map { (s + Int64($0 * 1e9), s + Int64(($0 + length) * 1e9)) }, lie: lie)
        during(s)
        let status = take.finish(timeout: seconds + 10)
        _ = take.waitFor(2) { notesSince(notesBefore).contains { $0.hasPrefix("voice rate:") } }
        let found = audioSamples(take.output).map(loudStretches) ?? []
        let errors = found.count == bursts.count ? zip(found, bursts).map { ($0.0 - $1) * 1000 } : []
        return (take, status, errors, describeStretches(found), notesSince(notesBefore))
    } catch {
        check("\(name): the take runs", false, "\(error)")
        return nil
    }
}

func landed(_ errors: [Double]) -> Bool { !errors.isEmpty && errors.allSatisfy { abs($0) <= tolerance * 1000 } }
func ms(_ errors: [Double]) -> String { errors.isEmpty ? "wrong burst count" : errors.map { String(format: "%+.2f", $0) }.joined(separator: ", ") + " ms" }

print("loopback: aligned")
if let r = remoteTake("aligned", seconds: 3, bursts: [1.0, 2.0]) {
    check("exits 0, the mic line names the m3", r.status == 0 && r.take.lines("windowclip:mic open") == ["windowclip:mic open MacBook Air Microphone (fake m3)"],
          r.take.lines("windowclip:mic").joined(separator: " | "))
    check("bursts land within ±15 ms of when the m3 spoke them", landed(r.errors), "\(ms(r.errors)); found \(r.found)")
    let (agree, detail) = durationsAgree(r.take.output)
    check("the audio track runs as long as the video", agree, detail)
    let line = r.notes.first { $0.hasPrefix("voice rate:") } ?? "no rate line"
    let mic = line.split(separator: " ").first { $0.hasPrefix("mic=") }.flatMap { Double($0.dropFirst(4).dropLast(3)) }
    check("the rate line reads the injected mic rate (300 ppm against this Mac) within 30 ppm, the clock fit's early spread", mic.map { abs($0 - 300) < 30 } == true, line)
}

print("loopback: control, an m3 whose pts are 20 ms late")
if let r = remoteTake("control", seconds: 3, bursts: [1.0, 2.0], lie: 20_000_000) {
    check("a 20 ms lie reads as 20 ms (±3), so ±15 ms can tell", r.errors.count == 2 && r.errors.allSatisfy { abs($0 - 20) <= 3 } && !landed(r.errors),
          "\(ms(r.errors)); found \(r.found)")
}

print("loopback: the link drops for 0.4 s mid-take")
if let r = remoteTake("reconnect", seconds: 3, bursts: [0.8, 2.2], during: { s in
    waitUntil(s + 1_300_000_000)
    link.cut()
    waitUntil(s + 1_700_000_000)
    link = DelayLink(m3: m3)
    connect()
}) {
    check("one mic lost line, and the take is saved", r.status == 0 && r.take.lines("windowclip:mic lost").count == 1,
          r.take.lines("windowclip:mic lost").joined(separator: " | "))
    check("voice before and after the drop lands within ±15 ms", landed(r.errors), "\(ms(r.errors)); found \(r.found)")
    let (agree, detail) = durationsAgree(r.take.output)
    check("the track runs as long as the video", agree, detail)
}

print("loopback: the m3 sleeps for 0.4 s mid-take (its clock stops; a new epoch)")
if let r = remoteTake("sleep", seconds: 3, bursts: [0.8, 2.3], during: { s in
    m3.addSleep(from: s + 1_200_000_000, to: s + 1_600_000_000)
}) {
    let counters = relay.counters()
    check("voice before and after the sleep lands within ±15 ms, not 400 ms off", r.status == 0 && landed(r.errors),
          "\(ms(r.errors)); found \(r.found); \(counters.stale) stale packets dropped")
    let (agree, detail) = durationsAgree(r.take.output)
    check("the track runs as long as the video", agree, detail)
}

relay.stop()
print("loopback: \(failures) failing")
exit(failures == 0 ? 0 : 1)

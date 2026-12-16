import Foundation

/// Remote voice, the receiving side: takes the sender's link and the recorder's
/// stream socket, and turns the sender's audio, stamped on its own host clock,
/// into recorder frames stamped on this Mac's (`RecorderStreamFrame`).
///
/// The core holds every rule and does no IO, so it can be driven with any clock:
/// - It pings the sender, fast until the clock is synced and then every 0.5 s,
///   which also keeps the link alive.
/// - A new epoch starts the clock from nothing. Audio that comes before it is
///   synced again is held (up to `heldLimit`) and sent once it is, never stamped
///   with a stale offset. Audio of an epoch already left is dropped. A link that
///   comes back under the same epoch is the same clock, and keeps its sync.
/// - A lost link is an `L` to the recorder, whose socket stays open: a sender
///   that comes back within the take is sent `open` again and its voice lands in place.
/// - It measures the sender's mic rate over each take (`VoiceRateMeter`), so
///   the take log can say how far it runs from this Mac's host clock.
final class VoiceRelayCore {
    enum Output: Equatable {
        case toSender(VoiceMessage)
        case toRecorder([UInt8])
    }

    static let fastPing: Int64 = 20_000_000
    static let ping: Int64 = 500_000_000
    static let heldLimit = 48_000

    private(set) var clock = ClockEstimator()
    private(set) var epoch: UInt64?
    private var leftEpochs: Set<UInt64> = []
    private(set) var senderName: String?
    private var senderUp = false
    private var take: UInt64?
    private var helloSent = false
    private var held: [(pts: Int64, rate: UInt32, samples: [Int16])] = []
    private var heldCount = 0
    private var nextPing: Int64 = 0
    private var seq: UInt32 = 0

    private(set) var relayedPackets = 0
    private(set) var droppedStale = 0
    private(set) var droppedHeld = 0

    private(set) var meter = VoiceRateMeter()

    func recorderConnected(take: UInt64) -> [Output] {
        self.take = take
        helloSent = false
        meter = VoiceRateMeter()
        var out: [Output] = []
        if let senderName { out.append(.toRecorder(RecorderStreamFrame.hello(senderName))); helloSent = true }
        if senderUp { out.append(.toSender(.open(take: take))) }
        return out
    }

    func recorderGone() -> [Output] {
        guard let take else { return [] }
        self.take = nil
        held = []
        heldCount = 0
        return senderUp ? [.toSender(.close(take: take))] : []
    }

    func senderConnected(now: Int64) {
        senderUp = true
        meter.breakRun()
        held = []
        heldCount = 0
        nextPing = now
    }

    func senderGone(reason: String) -> [Output] {
        senderUp = false
        held = []
        heldCount = 0
        return take == nil ? [] : [.toRecorder(RecorderStreamFrame.lost(VoiceCopy.linkLost(senderName ?? "the other Mac")))]
    }

    func tick(now: Int64) -> [Output] {
        guard senderUp, now >= nextPing else { return [] }
        seq &+= 1
        nextPing = now + (clock.isSynced ? Self.ping : Self.fastPing)
        return [.toSender(.ping(seq: seq, t1: now))]
    }

    /// `now` is when the message was read off the link, on this Mac's host clock.
    func receive(_ message: VoiceMessage, now: Int64) -> [Output] {
        switch message {
        case let .hello(_, epoch, name):
            senderName = name
            adopt(epoch)
            var out: [Output] = []
            if take != nil, !helloSent { out.append(.toRecorder(RecorderStreamFrame.hello(name))); helloSent = true }
            if let take { out.append(.toSender(.open(take: take))) }
            return out
        case let .pong(_, t1, t2, t3, epoch):
            guard !leftEpochs.contains(epoch) else { droppedStale += 1; return [] }
            adopt(epoch)
            let wasSynced = clock.isSynced
            clock.add(ClockSample(t1: t1, t2: t2, t3: t3, t4: now))
            guard !wasSynced, clock.isSynced else { return [] }
            return releaseHeld()
        case let .audio(epoch, pts, rate, samples):
            guard !leftEpochs.contains(epoch) else { droppedStale += 1; return [] }
            adopt(epoch)
            if take != nil { meter.add(pts: pts, samples: samples.count) }
            guard clock.isSynced else {
                hold(pts: pts, rate: rate, samples: samples)
                return []
            }
            return relay(pts: pts, rate: rate, samples: samples)
        case let .lost(reason):
            return take == nil ? [] : [.toRecorder(RecorderStreamFrame.lost(reason))]
        case .open, .close, .ping:
            return []
        }
    }

    private func adopt(_ new: UInt64) {
        guard new != epoch else { return }
        if let epoch { leftEpochs.insert(epoch) }
        epoch = new
        clock = ClockEstimator()
        meter.breakRun()
        held = []
        heldCount = 0
        nextPing = 0
    }

    /// The take's mic rate as a take-log line, or nil with too little audio.
    func rateLine() -> String? {
        guard let vsSender = meter.ppm else { return nil }
        let seconds = String(format: "%.1f", meter.seconds)
        guard let rate = clock.model?.rate, clock.samples.count > 1,
              let first = clock.samples.first, let last = clock.samples.last,
              last.relayMid - first.relayMid >= ClockEstimator.spanForRate else {
            return String(format: "voice rate: mic=? vs-sender=%+.1fppm sender-clock=unfit audio=%@s", vsSender, seconds)
        }
        return String(format: "voice rate: mic=%+.1fppm vs-sender=%+.1fppm sender-clock=%+.1fppm audio=%@s",
                      vsSender + rate * 1e6, vsSender, rate * 1e6, seconds)
    }

    private func hold(pts: Int64, rate: UInt32, samples: [Int16]) {
        held.append((pts, rate, samples))
        heldCount += samples.count
        while heldCount > Self.heldLimit, let first = held.first {
            held.removeFirst()
            heldCount -= first.samples.count
            droppedHeld += first.samples.count
        }
    }

    private func releaseHeld() -> [Output] {
        let packets = held
        held = []
        heldCount = 0
        return packets.flatMap { relay(pts: $0.pts, rate: $0.rate, samples: $0.samples) }
    }

    private func relay(pts: Int64, rate: UInt32, samples: [Int16]) -> [Output] {
        guard take != nil, let local = clock.toRelay(pts) else { return [] }
        relayedPackets += 1
        return [.toRecorder(RecorderStreamFrame.audio(pts: local, rate: rate, samples: samples))]
    }
}

/// The relay's IO. It lives as long as the sender's link, which is handed in
/// as a connected fd and pinged all along, so a take starts on a warm clock.
/// Each take gets its own unix socket for the recorder (`beginTake`, before the
/// recorder is spawned). Everything the core sees runs on one queue; each read
/// is stamped with the clock as it returns, before it waits for the queue.
final class VoiceRelay {
    private let clock: () -> Int64
    private let note: (String) -> Void
    private let queue = DispatchQueue(label: "windowclip.voice.relay")
    private let core = VoiceRelayCore()
    private var recorder: Int32 = -1
    private var sender: Int32 = -1
    private var pendingTake: (path: String, take: UInt64)?
    private var timer: DispatchSourceTimer?

    init(clock: @escaping () -> Int64 = hostNanos, note: @escaping (String) -> Void = { _ in }) {
        self.clock = clock
        self.note = note
    }

    func start() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            perform(core.tick(now: clock()))
        }
        self.timer = timer
        timer.resume()
    }

    /// Listens on `socketPath` for this take's recorder. When it hangs up, the
    /// take is closed on the sender and its rate line goes to `note`.
    func beginTake(socketPath: String, take: UInt64) throws {
        let listener = try unixListen(socketPath)
        queue.sync { pendingTake = (socketPath, take) }
        Thread { [weak self] in
            let fd = accept(listener, nil, nil)
            close(listener)
            unlink(socketPath)
            guard fd >= 0, let self else { return }
            let claimed = queue.sync {
                guard self.pendingTake?.path == socketPath else { return false }
                self.pendingTake = nil
                return true
            }
            guard claimed else { close(fd); return }
            noSigpipe(fd)
            queue.sync {
                self.recorder = fd
                self.perform(self.core.recorderConnected(take: take))
            }
            var byte: UInt8 = 0
            while read(fd, &byte, 1) > 0 {}
            queue.sync {
                self.perform(self.core.recorderGone())
                if let line = self.core.rateLine() { self.note(line) }
                if self.recorder == fd { self.recorder = -1 }
            }
            close(fd)
        }.start()
    }

    /// For a take whose recorder never connected (it failed to spawn, or died
    /// first): its listener and socket file go, and the sender never hears of it.
    func abandonTake() {
        let path: String? = queue.sync {
            defer { pendingTake = nil }
            return pendingTake?.path
        }
        guard let path else { return }
        let fd = unixConnect(path)
        if fd >= 0 { close(fd) }
    }

    /// True while a sender's link is up, whether or not its clock is synced yet.
    var senderLinked: Bool { queue.sync { sender >= 0 } }

    /// A connected link to a sender; a link already attached is closed first.
    func attachSender(_ fd: Int32) {
        noSigpipe(fd)
        queue.sync {
            if sender >= 0 { shutdown(sender, SHUT_RDWR) }
            sender = fd
            core.senderConnected(now: clock())
        }
        Thread { [weak self] in self?.readSender(fd) }.start()
    }

    func stop() {
        queue.sync {
            timer?.cancel()
            timer = nil
            if sender >= 0 { shutdown(sender, SHUT_RDWR) }
            if recorder >= 0 { shutdown(recorder, SHUT_RDWR) }
        }
    }

    /// For the suites: the core's counters, read on its queue.
    func counters() -> (relayed: Int, stale: Int, held: Int) {
        queue.sync { (core.relayedPackets, core.droppedStale, core.droppedHeld) }
    }

    var isSynced: Bool { queue.sync { core.clock.isSynced } }
    var clockRatePPM: Double? { queue.sync { core.clock.model.map { $0.rate * 1e6 } } }

    private func readSender(_ fd: Int32) {
        var parser = VoiceWireParser()
        var buffer = [UInt8](repeating: 0, count: 16 * 1024)
        var reason = "the link closed"
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            let now = clock()
            if n <= 0 { break }
            let messages = parser.feed(buffer[0..<n])
            if let failure = parser.failure { reason = failure; break }
            queue.sync { for m in messages { perform(core.receive(m, now: now)) } }
        }
        queue.sync {
            guard sender == fd else { return }
            note("voice: sender lost: \(reason)")
            sender = -1
            perform(core.senderGone(reason: reason))
        }
        close(fd)
    }

    private func perform(_ outputs: [VoiceRelayCore.Output]) {
        for output in outputs {
            switch output {
            case let .toSender(message): if sender >= 0 { writeAll(sender, message.frame) }
            case let .toRecorder(bytes): if recorder >= 0 { writeAll(recorder, bytes) }
            }
        }
    }
}

func noSigpipe(_ fd: Int32) {
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
}

@discardableResult
func writeAll(_ fd: Int32, _ bytes: [UInt8]) -> Bool {
    var sent = 0
    while sent < bytes.count {
        let n = bytes.withUnsafeBytes { write(fd, $0.baseAddress! + sent, bytes.count - sent) }
        if n <= 0 { return false }
        sent += n
    }
    return true
}

private func unixAddress(_ path: String) -> sockaddr_un? {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else { return nil }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
        raw[path.utf8.count] = 0
    }
    return address
}

/// A connected unix socket, or -1.
func unixConnect(_ path: String) -> Int32 {
    guard var address = unixAddress(path) else { return -1 }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    if connected != 0 { close(fd); return -1 }
    return fd
}

func unixListen(_ path: String) throws -> Int32 {
    guard var address = unixAddress(path) else {
        throw NSError(domain: "voice", code: 1, userInfo: [NSLocalizedDescriptionKey: "socket path too long: \(path)"])
    }
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    let bound = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard fd >= 0, bound == 0, listen(fd, 1) == 0 else {
        let reason = String(cString: strerror(errno))
        if fd >= 0 { close(fd) }
        throw NSError(domain: "voice", code: 2, userInfo: [NSLocalizedDescriptionKey: "cannot listen on \(path): \(reason)"])
    }
    return fd
}

/// How fast the sender's mic runs, from its own packets: a least-squares line of
/// pts (on the sender's clock) against the running sample count, pooled over
/// unbroken runs. A run breaks at a new link, a new epoch, or a pts that lands
/// more than 20 ms from where the samples say it should. Against this Mac's
/// clock, the rate adds the sender clock's own rate from `ClockEstimator`.
struct VoiceRateMeter {
    static let nominal = 1e9 / 48_000
    static let breakAt = 20_000_000.0
    private var origin: Int64?
    private var index = 0.0
    private var n = 0.0, sx = 0.0, sy = 0.0, sxx = 0.0, sxy = 0.0
    private var pooledSxx = 0.0, pooledSxy = 0.0
    private(set) var seconds = 0.0

    mutating func breakRun() {
        if n >= 2 {
            pooledSxx += sxx - sx * sx / n
            pooledSxy += sxy - sx * sy / n
        }
        origin = nil
        index = 0; n = 0; sx = 0; sy = 0; sxx = 0; sxy = 0
    }

    mutating func add(pts: Int64, samples: Int) {
        if let origin, abs(Double(pts - origin) - index * Self.nominal) > Self.breakAt { breakRun() }
        if origin == nil { origin = pts }
        let y = Double(pts - origin!)
        n += 1; sx += index; sy += y; sxx += index * index; sxy += index * y
        index += Double(samples)
        seconds += Double(samples) / 48_000
    }

    /// Parts per million fast against the sender's host clock; nil under 1 s of audio.
    var ppm: Double? {
        var m = self
        m.breakRun()
        guard m.pooledSxx > 0, seconds >= 1 else { return nil }
        return (Self.nominal / (m.pooledSxy / m.pooledSxx) - 1) * 1e6
    }
}

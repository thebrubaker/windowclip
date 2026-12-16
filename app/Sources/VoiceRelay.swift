import Foundation

/// Remote voice, the receiving side: takes the sender's link and the recorder's
/// stream socket, and turns the sender's audio, stamped on its own host clock,
/// into recorder frames stamped on this Mac's (`RecorderStreamFrame`).
///
/// The core holds every rule and does no IO, so it can be driven with any clock:
/// - It pings the sender, fast until the clock is synced and then every 0.5 s,
///   which also keeps the link alive.
/// - A new link or a new epoch starts the clock from nothing. Audio that comes
///   before it is synced again is held (up to `heldLimit`) and sent once it is,
///   never stamped with a stale offset. Audio of an epoch already left is dropped.
/// - A lost link is an `L` to the recorder, whose socket stays open: a sender
///   that comes back within the take is sent `open` again and its voice lands in place.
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

    func recorderConnected(take: UInt64) -> [Output] {
        self.take = take
        helloSent = false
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
        epoch = nil
        clock.reset()
        held = []
        heldCount = 0
        nextPing = now
    }

    func senderGone(reason: String) -> [Output] {
        senderUp = false
        clock.reset()
        held = []
        heldCount = 0
        return take == nil ? [] : [.toRecorder(RecorderStreamFrame.lost("the sender went away: \(reason)"))]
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
        held = []
        heldCount = 0
        nextPing = 0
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

/// The relay's IO: a unix socket the recorder connects to (it must listen
/// before the recorder is spawned), and a sender link handed in as a connected
/// fd. Everything the core sees runs on one queue; each read is stamped with
/// the clock as it returns, before it waits for the queue.
final class VoiceRelay {
    let socketPath: String
    let take: UInt64
    private let clock: () -> Int64
    private let note: (String) -> Void
    private let queue = DispatchQueue(label: "windowclip.voice.relay")
    private let core = VoiceRelayCore()
    private var listener: Int32 = -1
    private var recorder: Int32 = -1
    private var sender: Int32 = -1
    private var timer: DispatchSourceTimer?

    init(socketPath: String, take: UInt64, clock: @escaping () -> Int64 = hostNanos, note: @escaping (String) -> Void = { _ in }) {
        self.socketPath = socketPath
        self.take = take
        self.clock = clock
        self.note = note
    }

    /// Listens for the recorder and starts pinging whichever sender is attached.
    func start() throws {
        listener = try unixListen(socketPath)
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now(), repeating: .milliseconds(5), leeway: .milliseconds(1))
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            perform(core.tick(now: clock()))
        }
        self.timer = timer
        timer.resume()
        let listener = listener
        Thread { [weak self] in
            let fd = accept(listener, nil, nil)
            guard fd >= 0, let self else { return }
            noSigpipe(fd)
            queue.sync {
                self.recorder = fd
                self.perform(self.core.recorderConnected(take: self.take))
            }
            var byte: UInt8 = 0
            while read(fd, &byte, 1) > 0 {}
            queue.sync { self.perform(self.core.recorderGone()) }
        }.start()
    }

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
            if listener >= 0 { close(listener); listener = -1; unlink(socketPath) }
        }
    }

    /// For the suites: the core's counters, read on its queue.
    func counters() -> (relayed: Int, stale: Int, held: Int) {
        queue.sync { (core.relayedPackets, core.droppedStale, core.droppedHeld) }
    }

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

func unixListen(_ path: String) throws -> Int32 {
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    guard path.utf8.count < MemoryLayout.size(ofValue: address.sun_path) else {
        throw NSError(domain: "voice", code: 1, userInfo: [NSLocalizedDescriptionKey: "socket path too long: \(path)"])
    }
    withUnsafeMutableBytes(of: &address.sun_path) { raw in
        raw.copyBytes(from: path.utf8)
        raw[path.utf8.count] = 0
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

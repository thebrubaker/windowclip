import Foundation

/// Where the sender's voice comes from: the mic in the app, a synthetic tone in
/// the suites. `deliver` takes each packet's first sample's time on the
/// sender's host clock (ns) and 48 kHz mono samples; `lost` says the capture
/// stopped by itself, or never started.
protocol VoiceCapture: AnyObject {
    func start(_ deliver: @escaping (_ pts: Int64, _ samples: [Int16]) -> Void, lost: @escaping (_ reason: String) -> Void)
    func stop()
}

/// Remote voice, the sending side, on one connected link: a hello, a pong for
/// every ping, and the capture running between `open` and `close` (or until
/// the link goes). `epoch` is read for every pong and packet, so a clock jump
/// the sender notices reaches the relay with the next message.
///
/// The mic closes, and the link with it, when nothing arrives for
/// `limits.keepalive` (the relay pings every 0.5 s). A take's mic closes for
/// good after `limits.cap`, and the relay is told it was lost.
final class VoiceSender {
    struct Limits {
        var keepalive: TimeInterval = 5
        var cap: Int64 = 30 * 60 * 1_000_000_000
    }

    private let fd: Int32
    private let name: String
    private let epoch: () -> UInt64
    private let clock: () -> Int64
    private let capture: VoiceCapture
    private let limits: Limits
    private let note: (String) -> Void
    private let writeLock = NSLock()
    private var closed = false
    private var capturing: (take: UInt64, since: Int64)?
    private var cappedTakes: Set<UInt64> = []

    init(fd: Int32, name: String, epoch: @escaping () -> UInt64, clock: @escaping () -> Int64 = hostNanos,
         capture: VoiceCapture, limits: Limits = Limits(), note: @escaping (String) -> Void = { _ in }) {
        self.fd = fd
        self.name = name
        self.epoch = epoch
        self.clock = clock
        self.capture = capture
        self.limits = limits
        self.note = note
        noSigpipe(fd)
        let whole = limits.keepalive.rounded(.down)
        var timeout = timeval(tv_sec: Int(whole), tv_usec: Int32((limits.keepalive - whole) * 1e6))
        setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &timeout, socklen_t(MemoryLayout<timeval>.size))
    }

    /// Sends the hello and answers the link on a thread of its own until it
    /// closes; `ended` gets why, once the mic and the fd are closed.
    func start(ended: @escaping (String) -> Void = { _ in }) {
        send(.hello(version: VoiceWire.version, epoch: epoch(), name: name))
        Thread { [self] in ended(readLoop()) }.start()
    }

    /// Ends the link from this side; the read loop closes the mic.
    func stop() {
        writeLock.withLock { if !closed { shutdown(fd, SHUT_RDWR) } }
    }

    private func send(_ message: VoiceMessage) {
        writeLock.withLock { if !closed { _ = writeAll(fd, message.frame) } }
    }

    private func readLoop() -> String {
        var parser = VoiceWireParser(expectsHello: false)
        var buffer = [UInt8](repeating: 0, count: 4096)
        var reason = "the link closed"
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            let t2 = clock()
            if n < 0, errno == EAGAIN || errno == EWOULDBLOCK {
                reason = "no keepalive for \(limits.keepalive) s"
                break
            }
            if n <= 0 { break }
            let messages = parser.feed(buffer[0..<n])
            if let failure = parser.failure { reason = failure; break }
            for message in messages {
                switch message {
                case let .ping(seq, t1):
                    let e = epoch()
                    send(.pong(seq: seq, t1: t1, t2: t2, t3: clock(), epoch: e))
                case let .open(take): startCapture(take)
                case let .close(take): stopCapture("take \(take) closed")
                default: break
                }
            }
            if let capturing, clock() - capturing.since >= limits.cap {
                cappedTakes.insert(capturing.take)
                stopCapture("the cap")
                send(.lost(reason: VoiceCopy.capReached))
            }
        }
        stopCapture(reason)
        writeLock.withLock {
            closed = true
            close(fd)
        }
        return reason
    }

    private func startCapture(_ take: UInt64) {
        guard capturing == nil, !cappedTakes.contains(take) else { return }
        capturing = (take, clock())
        note("voice: mic open for take \(take)")
        capture.start({ [weak self] pts, samples in
            guard let self else { return }
            send(.audio(epoch: epoch(), pts: pts, rate: 48_000, samples: samples))
        }, lost: { [weak self] reason in
            guard let self else { return }
            note("voice: mic lost: \(reason)")
            send(.lost(reason: reason))
        })
    }

    private func stopCapture(_ why: String) {
        guard let take = capturing?.take else { return }
        capturing = nil
        capture.stop()
        note("voice: mic closed for take \(take): \(why)")
    }
}

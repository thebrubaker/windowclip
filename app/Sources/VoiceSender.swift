import Foundation

/// Where the sender's voice comes from: the mic in the app, a synthetic tone in
/// the suites. `deliver` takes each packet's first sample's time on the
/// sender's host clock (ns) and 48 kHz mono samples.
protocol VoiceCapture: AnyObject {
    func start(_ deliver: @escaping (_ pts: Int64, _ samples: [Int16]) -> Void)
    func stop()
}

/// Remote voice, the sending side, on one connected link: a hello, a pong for
/// every ping, and the capture running between `open` and `close` (or until
/// the link goes). `epoch` is read for every pong and packet, so a clock jump
/// the sender notices reaches the relay with the next message.
final class VoiceSender {
    private let fd: Int32
    private let name: String
    private let epoch: () -> UInt64
    private let clock: () -> Int64
    private let capture: VoiceCapture
    private let writeLock = NSLock()
    private var capturing = false

    init(fd: Int32, name: String, epoch: @escaping () -> UInt64, clock: @escaping () -> Int64 = hostNanos, capture: VoiceCapture) {
        self.fd = fd
        self.name = name
        self.epoch = epoch
        self.clock = clock
        self.capture = capture
        noSigpipe(fd)
    }

    /// Sends the hello and answers the link on a thread of its own until it closes.
    func start() {
        send(.hello(version: VoiceWire.version, epoch: epoch(), name: name))
        Thread { [self] in readLoop() }.start()
    }

    private func send(_ message: VoiceMessage) {
        writeLock.withLock { _ = writeAll(fd, message.frame) }
    }

    private func readLoop() {
        var parser = VoiceWireParser(expectsHello: false)
        var buffer = [UInt8](repeating: 0, count: 4096)
        while true {
            let n = buffer.withUnsafeMutableBytes { read(fd, $0.baseAddress, $0.count) }
            let t2 = clock()
            if n <= 0 { break }
            let messages = parser.feed(buffer[0..<n])
            if parser.failure != nil { break }
            for message in messages {
                switch message {
                case let .ping(seq, t1):
                    let e = epoch()
                    writeLock.withLock { _ = writeAll(fd, VoiceMessage.pong(seq: seq, t1: t1, t2: t2, t3: clock(), epoch: e).frame) }
                case .open: startCapture()
                case .close: stopCapture()
                default: break
                }
            }
        }
        stopCapture()
        close(fd)
    }

    private func startCapture() {
        guard !capturing else { return }
        capturing = true
        capture.start { [weak self] pts, samples in
            guard let self else { return }
            send(.audio(epoch: epoch(), pts: pts, rate: 48_000, samples: samples))
        }
    }

    private func stopCapture() {
        guard capturing else { return }
        capturing = false
        capture.stop()
    }
}

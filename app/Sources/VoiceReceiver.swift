import Foundation

/// An extra condition on using the sender's voice, asked with the sender's
/// address at each quick take. The app sets none: the m3 links only while its
/// Screen Sharing app runs, so on this Mac a linked sender is the rule.
protocol ScreenSharingCheck {
    func isLive(from address: String) -> Bool
}

/// Remote voice on the receiving Mac: a TCP listener for the sender's link and
/// the one `VoiceRelay` that outlives any single link, so a sender that comes
/// back mid-take lands in place. At each quick take it decides between the
/// sender's voice and this Mac's mic.
final class VoiceReceiver {
    struct Config: Equatable {
        var listen: String
        var port: UInt16
        var allow: [String]
    }

    enum Decision: Equatable {
        case stream(source: String, from: String)
        case local(reason: String)
    }

    let config: Config
    private let socketDirectory: URL
    private let screenSharing: ScreenSharingCheck?
    private let note: (String) -> Void
    private let lock = NSLock()
    private var listener: Int32 = -1
    private var stopped = false
    private var relay: VoiceRelay?
    private var peer: String?
    private var streamTake: Int?
    private var lastStreamTake: Int?
    private(set) var boundPort: UInt16 = 0

    init(config: Config, socketDirectory: URL, screenSharing: ScreenSharingCheck? = nil,
         note: @escaping (String) -> Void) {
        self.config = config
        self.socketDirectory = socketDirectory
        self.screenSharing = screenSharing
        self.note = note
    }

    /// Loopback, or the tailnet's 100.64.0.0/10: never a wildcard, never a LAN address.
    static func bindable(_ address: String) -> Bool {
        var a = in_addr()
        guard inet_pton(AF_INET, address, &a) == 1 else { return false }
        let ip = UInt32(bigEndian: a.s_addr)
        return ip >> 24 == 127 || ip & 0xFFC0_0000 == 0x6440_0000
    }

    func start() throws {
        guard Self.bindable(config.listen) else {
            throw NSError(domain: "voice", code: 3, userInfo: [NSLocalizedDescriptionKey:
                "remote voice listens on loopback or a tailnet address only, not \(config.listen)"])
        }
        var address = sockaddr_in()
        address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        address.sin_family = sa_family_t(AF_INET)
        address.sin_port = config.port.bigEndian
        inet_pton(AF_INET, config.listen, &address.sin_addr)
        let fd = socket(AF_INET, SOCK_STREAM, 0)
        var on: Int32 = 1
        setsockopt(fd, SOL_SOCKET, SO_REUSEADDR, &on, socklen_t(MemoryLayout<Int32>.size))
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
        }
        guard fd >= 0, bound == 0, Darwin.listen(fd, 4) == 0 else {
            let reason = String(cString: strerror(errno))
            if fd >= 0 { close(fd) }
            throw NSError(domain: "voice", code: 4, userInfo: [NSLocalizedDescriptionKey:
                "cannot listen on \(config.listen):\(config.port): \(reason)"])
        }
        var actual = sockaddr_in()
        var length = socklen_t(MemoryLayout<sockaddr_in>.size)
        _ = withUnsafeMutablePointer(to: &actual) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { getsockname(fd, $0, &length) }
        }
        lock.withLock { listener = fd; boundPort = UInt16(bigEndian: actual.sin_port) }
        note("voice: listening on \(config.listen):\(boundPort) for \(config.allow.joined(separator: ", "))")
        Thread { [weak self] in self?.acceptLoop(fd) }.start()
    }

    func stop() {
        let (fd, port, relay) = lock.withLock { () -> (Int32, UInt16, VoiceRelay?) in
            stopped = true
            defer { listener = -1; self.relay = nil }
            return (listener, boundPort, self.relay)
        }
        relay?.stop()
        guard fd >= 0 else { return }
        let wake = tcpConnect(config.listen, port)
        if wake >= 0 { close(wake) }
    }

    /// True while a sender's link is up now.
    var linked: Bool { lock.withLock { relay }?.senderLinked ?? false }

    /// Called before a quick take's recorder spawns.
    func beginQuickTake(_ take: Int) -> Decision {
        guard let relay = lock.withLock({ relay }), relay.senderLinked, let from = lock.withLock({ peer }) else {
            return .local(reason: "no sender linked")
        }
        if let screenSharing, !screenSharing.isLive(from: from) {
            return .local(reason: "sender linked, no Screen Sharing from \(from)")
        }
        let path = socketDirectory.appendingPathComponent("voice-\(getpid())-\(take).sock").path
        do {
            try relay.beginTake(socketPath: path, take: UInt64(take))
        } catch {
            return .local(reason: "no take socket: \(error.localizedDescription)")
        }
        lock.withLock { streamTake = take; lastStreamTake = take }
        return .stream(source: "stream:\(path)", from: from)
    }

    /// Called once the take's recorder has exited, or the take never started.
    func endQuickTake(_ take: Int) {
        let relay: VoiceRelay? = lock.withLock {
            guard streamTake == take else { return nil }
            streamTake = nil
            return self.relay
        }
        relay?.abandonTake()
    }

    private func relayNote(_ line: String) {
        let (current, last) = lock.withLock { (streamTake, lastStreamTake) }
        if line.hasPrefix("voice rate:"), let last { return note("take \(last): \(line)") }
        note(current.map { "take \($0): \(line)" } ?? line)
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            var address = sockaddr_in()
            var length = socklen_t(MemoryLayout<sockaddr_in>.size)
            let link = withUnsafeMutablePointer(to: &address) {
                $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { accept(fd, $0, &length) }
            }
            if lock.withLock({ stopped }) {
                if link >= 0 { close(link) }
                break
            }
            guard link >= 0 else {
                if errno == EINTR || errno == ECONNABORTED { continue }
                note("voice: stopped listening: \(String(cString: strerror(errno)))")
                break
            }
            var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            inet_ntop(AF_INET, &address.sin_addr, &text, socklen_t(INET_ADDRSTRLEN))
            let from = String(cString: text)
            guard config.allow.contains(from) else {
                note("voice: refused a link from \(from)")
                close(link)
                continue
            }
            var on: Int32 = 1
            setsockopt(link, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
            let relay = lock.withLock { () -> VoiceRelay in
                if let relay = self.relay { return relay }
                let made = VoiceRelay(note: { [weak self] in self?.relayNote($0) })
                made.start()
                self.relay = made
                return made
            }
            lock.withLock { peer = from }
            note("voice: sender linked from \(from)")
            relay.attachSender(link)
        }
        close(fd)
    }
}

/// A connected TCP socket to an IPv4 address, or -1.
func tcpConnect(_ host: String, _ port: UInt16) -> Int32 {
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return -1 }
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return -1 }
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    if connected != 0 { close(fd); return -1 }
    return fd
}

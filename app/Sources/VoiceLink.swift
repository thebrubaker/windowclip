import Foundation

/// Remote voice on the sending Mac: keeps one link to the receiver up while
/// the toggle is on and the Screen Sharing app runs, and drops it the moment
/// either stops. Each link is a `VoiceSender`, which opens the mic only when
/// the receiver opens a take.
final class VoiceLink {
    struct Config: Equatable {
        var host: String
        var port: UInt16
    }

    typealias Connector = (_ host: String, _ port: UInt16, _ timeout: TimeInterval) -> Result<Int32, ConnectFailure>
    struct ConnectFailure: Error, Equatable { let reason: String }

    static let connectTimeout: TimeInterval = 3
    static let firstRetry: TimeInterval = 1
    static let lastRetry: TimeInterval = 5

    let config: Config
    private let name: String
    private let capture: VoiceCapture
    private let epoch: () -> UInt64
    private let limits: VoiceSender.Limits
    private let connector: Connector
    private let note: (String) -> Void
    private let condition = NSCondition()
    private var enabled = false
    private var screenSharing = false
    private var stopped = false
    private var sender: VoiceSender?
    private var senderEnded = false
    private var attempts = 0

    /// Connect attempts so far.
    var connects: Int { condition.withLock { attempts } }

    init(config: Config, name: String, capture: VoiceCapture, epoch: @escaping () -> UInt64,
         limits: VoiceSender.Limits = .init(), connector: @escaping Connector = tcpConnect(_:_:within:),
         note: @escaping (String) -> Void) {
        self.config = config
        self.name = name
        self.capture = capture
        self.epoch = epoch
        self.limits = limits
        self.connector = connector
        self.note = note
    }

    private var wanted: Bool { enabled && screenSharing && !stopped }

    /// True while a link is up.
    var linked: Bool { condition.withLock { sender != nil && !senderEnded } }

    func start() throws {
        guard VoiceReceiver.bindable(config.host) else {
            throw NSError(domain: "voice", code: 5, userInfo: [NSLocalizedDescriptionKey:
                "remote voice sends to loopback or a tailnet address only, not \(config.host)"])
        }
        Thread { [weak self] in self?.run() }.start()
    }

    func stop() {
        condition.withLock {
            stopped = true
            sender?.stop()
            condition.broadcast()
        }
    }

    func set(enabled: Bool) { change { self.enabled = enabled } }
    func set(screenSharing: Bool) { change { self.screenSharing = screenSharing } }

    private func change(_ body: () -> Void) {
        let (before, after, why) = condition.withLock { () -> (Bool, Bool, String) in
            let before = wanted
            body()
            if !wanted { sender?.stop() }
            condition.broadcast()
            let why = !enabled ? "the toggle is off" : !screenSharing ? "Screen Sharing isn't running" : "stopped"
            return (before, wanted, why)
        }
        if before != after {
            note(after ? "voice: linking to \(config.host):\(config.port)" : "voice: not linking: \(why)")
        }
    }

    private func run() {
        var retry = Self.firstRetry
        var lastFailure: String?
        while true {
            condition.lock()
            while !wanted && !stopped { condition.wait() }
            if stopped { condition.unlock(); return }
            attempts += 1
            condition.unlock()

            switch connector(config.host, config.port, Self.connectTimeout) {
            case let .failure(failure):
                if failure.reason != lastFailure { note("voice: can't link to \(config.host):\(config.port): \(failure.reason)") }
                lastFailure = failure.reason
                pause(retry)
                retry = min(retry * 2, Self.lastRetry)
                continue
            case let .success(fd):
                lastFailure = nil
                retry = Self.firstRetry
                let sender = VoiceSender(fd: fd, name: name, epoch: epoch, capture: capture, limits: limits, note: note)
                condition.withLock {
                    self.sender = sender
                    senderEnded = false
                }
                note("voice: linked to \(config.host):\(config.port)")
                sender.start { [weak self] reason in
                    guard let self else { return }
                    self.condition.withLock {
                        self.senderEnded = true
                        self.condition.broadcast()
                    }
                    self.note("voice: link ended: \(reason)")
                }
                condition.lock()
                if !wanted { sender.stop() }
                while !senderEnded { condition.wait() }
                self.sender = nil
                let again = wanted
                condition.unlock()
                if again { pause(retry) }
            }
        }
    }

    /// Waits `seconds`, or less if the toggle, Screen Sharing or a stop changes things.
    private func pause(_ seconds: TimeInterval) {
        condition.lock()
        let until = Date().addingTimeInterval(seconds)
        let was = (enabled, screenSharing)
        while wanted, (enabled, screenSharing) == was, condition.wait(until: until) {}
        condition.unlock()
    }
}

/// A TCP socket connected to an IPv4 address within `timeout`, or why not.
func tcpConnect(_ host: String, _ port: UInt16, within timeout: TimeInterval) -> Result<Int32, VoiceLink.ConnectFailure> {
    var address = sockaddr_in()
    address.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    address.sin_family = sa_family_t(AF_INET)
    address.sin_port = port.bigEndian
    guard inet_pton(AF_INET, host, &address.sin_addr) == 1 else { return .failure(.init(reason: "not an IPv4 address")) }
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return .failure(.init(reason: String(cString: strerror(errno)))) }
    let flags = fcntl(fd, F_GETFL)
    _ = fcntl(fd, F_SETFL, flags | O_NONBLOCK)
    let connected = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
    if connected != 0 {
        guard errno == EINPROGRESS else {
            let reason = String(cString: strerror(errno))
            close(fd)
            return .failure(.init(reason: reason))
        }
        var poller = pollfd(fd: fd, events: Int16(POLLOUT), revents: 0)
        let ready = poll(&poller, 1, Int32(timeout * 1000))
        var error: Int32 = 0
        var length = socklen_t(MemoryLayout<Int32>.size)
        getsockopt(fd, SOL_SOCKET, SO_ERROR, &error, &length)
        guard ready == 1, error == 0 else {
            close(fd)
            return .failure(.init(reason: ready == 0 ? "no answer in \(Int(timeout)) s" : String(cString: strerror(error))))
        }
    }
    _ = fcntl(fd, F_SETFL, flags)
    var on: Int32 = 1
    setsockopt(fd, IPPROTO_TCP, TCP_NODELAY, &on, socklen_t(MemoryLayout<Int32>.size))
    return .success(fd)
}

/// What `remote-voice.json` makes this Mac: a receiver (`listen` and `allow`)
/// or a sender (`send`), never both. `port` is optional for either.
enum VoiceRole: Equatable {
    case receive(VoiceReceiver.Config)
    case send(VoiceLink.Config)

    struct ConfigError: Error, Equatable {
        let reason: String
        init(_ reason: String) { self.reason = reason }
    }

    static func parse(_ data: Data, defaultPort: UInt16) -> Result<VoiceRole, ConfigError> {
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failure(ConfigError("not a JSON object"))
        }
        let port: UInt16
        if let raw = json["port"] {
            guard let n = raw as? Int, (1...65535).contains(n) else { return .failure(ConfigError("\"port\" must be 1-65535")) }
            port = UInt16(n)
        } else {
            port = defaultPort
        }
        let receives = json["listen"] != nil || json["allow"] != nil
        if let send = json["send"] {
            guard !receives else { return .failure(ConfigError("both \"send\" and \"listen\"/\"allow\": pick one role")) }
            guard let host = send as? String else { return .failure(ConfigError("\"send\" must be an address")) }
            return .success(.send(.init(host: host, port: port)))
        }
        guard let listen = json["listen"] as? String else { return .failure(ConfigError("no \"listen\" address")) }
        guard let allow = json["allow"] as? [String], !allow.isEmpty else { return .failure(ConfigError("no \"allow\" addresses")) }
        return .success(.receive(.init(listen: listen, port: port, allow: allow)))
    }
}

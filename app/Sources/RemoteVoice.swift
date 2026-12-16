import Foundation

/// `remote-voice.json` in the app's own folder, so the dev and prod copies never
/// share one. No file: no listener, no link and no change to any take.
///
///   receiver: { "listen": "100.100.0.10", "allow": ["100.100.0.20"], "port": 47391 }
///   sender:   { "send": "100.100.0.10", "port": 47391 }
enum RemoteVoiceConfig {
    static var fileURL: URL { AppSupport.directory.appendingPathComponent("remote-voice.json") }

    static func defaultPort(for identity: AppIdentity) -> UInt16 { identity.kind == .prod ? 47391 : 47392 }

    /// Nil when there is no file; otherwise this Mac's role, or why the file can't be used.
    static func load(from url: URL = fileURL, identity: AppIdentity = .current) -> Result<VoiceRole, VoiceRole.ConfigError>? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return VoiceRole.parse(data, defaultPort: defaultPort(for: identity))
    }
}

/// The session's view of the receiver.
final class RemoteVoiceRoute: QuickVoiceRoute {
    let receiver: VoiceReceiver

    init(receiver: VoiceReceiver) { self.receiver = receiver }

    func beginQuickTake(_ take: Int) -> QuickVoice {
        switch receiver.beginQuickTake(take) {
        case let .stream(source, from): return .remote(source: source, from: from)
        case let .local(reason): return .local(reason: reason)
        }
    }

    func endQuickTake(_ take: Int) { receiver.endQuickTake(take) }

    /// Starts a receiver, or nil (and a log line) when it can't listen.
    static func start(_ config: VoiceReceiver.Config, socketDirectory: URL = AppSupport.directory) -> RemoteVoiceRoute? {
        let receiver = VoiceReceiver(config: config, socketDirectory: socketDirectory) { line in
            Log.write(line.hasPrefix("take ") ? "take" : "voice", line)
        }
        do {
            try FileManager.default.createDirectory(at: socketDirectory, withIntermediateDirectories: true)
            try receiver.start()
        } catch {
            Log.write("voice", "remote voice off: \(error.localizedDescription)")
            return nil
        }
        return RemoteVoiceRoute(receiver: receiver)
    }
}

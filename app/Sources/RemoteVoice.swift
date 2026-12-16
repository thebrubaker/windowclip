import Foundation

/// `remote-voice.json` in the app's own folder, so the dev and prod copies never
/// share one. No file: no listener and no change to any take.
///
///   { "listen": "100.100.0.10", "allow": ["100.100.0.20"], "port": 47391 }
enum RemoteVoiceConfig {
    static var fileURL: URL { AppSupport.directory.appendingPathComponent("remote-voice.json") }

    static func defaultPort(for identity: AppIdentity) -> UInt16 { identity.kind == .prod ? 47391 : 47392 }

    /// Nil when there is no file; otherwise the config, or why the file can't be used.
    static func load(from url: URL = fileURL, identity: AppIdentity = .current) -> Result<VoiceReceiver.Config, ConfigError>? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return .failure(ConfigError("not a JSON object"))
        }
        guard let listen = json["listen"] as? String else { return .failure(ConfigError("no \"listen\" address")) }
        guard let allow = json["allow"] as? [String], !allow.isEmpty else { return .failure(ConfigError("no \"allow\" addresses")) }
        let port: UInt16
        if let raw = json["port"] {
            guard let n = raw as? Int, (1...65535).contains(n) else { return .failure(ConfigError("\"port\" must be 1-65535")) }
            port = UInt16(n)
        } else {
            port = defaultPort(for: identity)
        }
        return .success(.init(listen: listen, port: port, allow: allow))
    }

    struct ConfigError: Error, Equatable {
        let reason: String
        init(_ reason: String) { self.reason = reason }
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

    /// Starts a receiver from the config file, or nil (and a log line) when there
    /// is no file or it can't be used.
    static func start(socketDirectory: URL = AppSupport.directory) -> RemoteVoiceRoute? {
        switch RemoteVoiceConfig.load() {
        case nil:
            return nil
        case let .failure(error):
            Log.write("voice", "remote voice off: \(RemoteVoiceConfig.fileURL.path): \(error.reason)")
            return nil
        case let .success(config):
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
}

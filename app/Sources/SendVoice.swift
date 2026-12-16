import AppKit
import SystemConfiguration

/// Remote voice on the sending Mac: the toggle (kept across launches, off until
/// turned on) and the Screen Sharing app's running state, fed to a `VoiceLink`.
@MainActor
final class RemoteVoiceSend {
    nonisolated static let screenSharingBundleId = "com.apple.ScreenSharing"
    static let toggleKey = "remoteVoiceSend"

    let link: VoiceLink
    private var observers: [NSObjectProtocol] = []

    private(set) var isOn: Bool {
        get { UserDefaults.standard.bool(forKey: Self.toggleKey) }
        set { UserDefaults.standard.set(newValue, forKey: Self.toggleKey) }
    }

    private init(link: VoiceLink) { self.link = link }

    /// Starts linking as the toggle and Screen Sharing allow, or nil (and a log line).
    static func start(_ config: VoiceLink.Config, identity: AppIdentity = .current) -> RemoteVoiceSend? {
        let name = (SCDynamicStoreCopyComputerName(nil, nil) as String?) ?? "this Mac"
        let epoch = VoiceEpochSource()
        let link = VoiceLink(config: config, name: name,
                             capture: MicVoiceCapture(sender: name, recordsMicrophone: identity.recordsMicrophone),
                             epoch: { epoch.read() }) { Log.write("voice", $0) }
        do {
            try link.start()
        } catch {
            Log.write("voice", "remote voice off: \(error.localizedDescription)")
            return nil
        }
        let send = RemoteVoiceSend(link: link)
        send.watchScreenSharing()
        link.set(enabled: send.isOn)
        Log.write("voice", "sending voice to \(config.host):\(config.port) as \(name); toggle \(send.isOn ? "on" : "off")")
        return send
    }

    func toggle() {
        isOn.toggle()
        Log.write("voice", "toggle \(isOn ? "on" : "off")")
        link.set(enabled: isOn)
    }

    func stop() {
        for observer in observers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        observers = []
        link.stop()
    }

    private func watchScreenSharing() {
        let center = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                guard app?.bundleIdentifier == Self.screenSharingBundleId else { return }
                MainActor.assumeIsolated { self?.readScreenSharing() }
            })
        }
        readScreenSharing()
    }

    private func readScreenSharing() {
        let running = NSWorkspace.shared.runningApplications.contains {
            $0.bundleIdentifier == Self.screenSharingBundleId && !$0.isTerminated
        }
        link.set(screenSharing: running)
    }
}

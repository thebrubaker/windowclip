import Foundation

/// While Screen Sharing is the app in front, this Mac's ⌥⌘R and quick-take keys belong to the
/// Mac on the other end: they are let go so the window forwards them, unless a take of this
/// Mac's is live, and a quick take's text is left on the clipboard rather than pasted into it.
enum HotkeyStepAside {
    static let screenSharing = "com.apple.ScreenSharing"
    static let remoteScreenApps: Set<String> = [screenSharing]

    static func isRemoteScreen(_ bundleId: String?) -> Bool {
        bundleId.map(remoteScreenApps.contains) ?? false
    }

    static func holdsKeys(front bundleId: String?, takeLive: Bool) -> Bool {
        takeLive || !isRemoteScreen(bundleId)
    }

    /// What the log and `state.json` say while the keys are let go.
    static let reason = "Screen Sharing is in front"
}

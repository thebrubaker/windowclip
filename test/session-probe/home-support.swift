import Foundation

/// Every quick take with no folder lands under here, never in the user's home.
@MainActor func isolateHome(_ scratch: String) {
    QuickRecordSettings.homeOverride = URL(fileURLWithPath: "\(scratch)/home/Probe", isDirectory: true)
}

import Foundation

/// Words remote voice puts on screen, from the copy-editor. The menu item shows
/// on the sending Mac; the reasons reach the receiving Mac's pill as the
/// "Mic lost" tooltip, so they are fragments with no period. `sender` is the
/// sending Mac's name. The Local Network prompt's text is in `app/identity.sh`.
enum VoiceCopy {
    static let sendToggle = "Use This Mic for Mac mini Takes"
    static let capReached = "30-minute limit reached"
    static func noPermission(_ sender: String) -> String { "No mic permission on \(sender)" }
    static func devBuild(_ sender: String) -> String { "Development build on \(sender) records no mic" }
    static func stopped(_ device: String?, on sender: String) -> String {
        device.map { "\($0) on \(sender) stopped" } ?? "Mic on \(sender) stopped"
    }
    static func linkLost(_ sender: String) -> String { "Lost connection to \(sender)" }
}

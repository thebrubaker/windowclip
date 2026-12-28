import Foundation

// What Backgrounds, RecentRecordings and BarShelf ask of the rest of the app.

let scratch: URL = {
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("wc-window-suite-\(getpid())")
    try! FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}()

enum AppSupport { static let directory = scratch.appendingPathComponent("app") }

enum Recorder {
    nonisolated(unsafe) static var defaultBackgroundURL: URL?
}

enum QuickRecordSettings {
    static func namesQuickTake(_ url: URL) -> Bool { false }
}

nonisolated(unsafe) var revealed: [URL] = []
func revealInFinder(_ url: URL) { revealed.append(url) }

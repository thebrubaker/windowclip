import AppKit

/// Probe A's recorder: no process, no files. Records what the session asked for.
@MainActor final class Recorder {
    static var prepares: [(output: String, background: String)] = []
    static var targets: [String] = []
    var onExit: (Int32) -> Void = { _ in }
    var onArmed: () -> Void = {}
    private(set) var outputURL: URL?
    private(set) var isArmed = false
    private(set) var isRunning = false
    var elapsed: TimeInterval { 3 }
    static var defaultPath = "/probe/Desktop/recording-DEFAULT.mp4"
    static func defaultOutputURL(now: Date = Date()) -> URL { URL(fileURLWithPath: defaultPath) }
    func prepare(windowID: CGWindowID, output: URL, background: URL?) throws {
        Recorder.prepares.append((output.path, background?.path ?? "<none>"))
        // A quick take's name is chosen at start, so the probe can't lay it down first.
        if !FileManager.default.fileExists(atPath: output.path) {
            FileManager.default.createFile(atPath: output.path, contents: Data("stub take".utf8))
        }
        outputURL = output; isRunning = true; isArmed = true
    }
    static var onGo: () -> Void = {}
    func go() { Self.onGo() }
    func stop() { isRunning = false; let cb = onExit; Task { @MainActor in cb(0) } }
    func cancel() { onExit = { _ in }; isRunning = false; outputURL = nil }
    func finishBeforeExit(timeout: TimeInterval) -> Int32? { onExit = { _ in }; isRunning = false; return 0 }
    static func describeExit(_ status: Int32) -> String { "exited \(status)" }
    static var measuring: TimeInterval = 0
    static func measuredDuration(of url: URL) async -> TimeInterval? {
        if measuring > 0 { try? await Task.sleep(for: .seconds(measuring)) }
        return 3
    }
}

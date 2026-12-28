// Quick record (DIG-2822): ⌘⇧; records the whole screen under the pointer at
// once, with no picker and no countdown, and the same key stops it. After the
// take is saved, the clipboard gets the file's path, or what the after-stop
// command printed for it. Off unless `quick-record.json` turns it on.

import AppKit
import Foundation

struct QuickRecordSettings: Equatable {
    var enabled = false
    /// Nil: a folder per day under `defaultHome`. Set: every take in that one folder.
    var folder: URL?
    var prefix = "recording-"
    /// Run as `<command> <video path>` through the user's login shell. Nil or
    /// blank: the clipboard gets the path.
    var command: String?
    /// The take's longer side, in pixels. A feedback take is read, not watched,
    /// so the default records a 4K screen at its 1920x1080 point size. Nil: the
    /// display's full pixel size, like every other screen take.
    var maxSide: Int? = QuickRecordSettings.defaultMaxSide
    /// Write `<stem>.events.jsonl` beside each quick take: the cursor path, clicks and scrolls,
    /// never keys. On unless the file says `"events": false`.
    var events = true
    /// Paste the text into the app in front once it's on the clipboard (needs
    /// Accessibility). On unless the file says `"paste": false`.
    var paste = true
    /// The hotkeys that start and stop a quick take, any of them. Read at launch only.
    var shortcuts = [QuickShortcut.standard]
    /// Why entries of the file's `"shortcut"` were not used, when they weren't.
    var shortcutProblems: [String] = []
    /// Delete a quick take's video (and its events sidecar) this many days after it was
    /// saved, keeping its transcript. Nil, the default: keep every video.
    var keepVideosDays: Double?
    /// The quick take's codec. H.264 unless the file says `"codec": "hevc"`; either
    /// way with a keyframe every `keyframeSeconds`, since a quick take is read, not scrubbed.
    var codec: TakeEncoding.Codec = .h264

    static let defaultMaxSide = 1920
    static let keyframeSeconds = 10
    static var fileURL: URL { AppSupport.directory.appendingPathComponent("quick-record.json") }

    /// Tests point this at a scratch folder, so no probe makes a folder in the user's home.
    nonisolated(unsafe) static var homeOverride: URL?
    /// `~/<app name>`: quick takes go in a folder per day under it unless the file names a folder.
    static var defaultHome: URL {
        homeOverride ?? FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent(AppIdentity.current.name, isDirectory: true)
    }

    static func load(from url: URL = fileURL) -> QuickRecordSettings {
        guard let data = try? Data(contentsOf: url),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        else { return QuickRecordSettings() }
        var settings = QuickRecordSettings()
        settings.enabled = json["enabled"] as? Bool ?? false
        if let folder = json["folder"] as? String, !folder.isEmpty {
            settings.folder = URL(fileURLWithPath: (folder as NSString).expandingTildeInPath, isDirectory: true)
        }
        if let prefix = json["prefix"] as? String { settings.prefix = prefix }
        if let command = json["command"] as? String, !command.trimmingCharacters(in: .whitespaces).isEmpty {
            settings.command = command
        }
        settings.maxSide = maxSide(json["maxSide"])
        settings.events = json["events"] as? Bool ?? true
        settings.paste = json["paste"] as? Bool ?? true
        (settings.shortcuts, settings.shortcutProblems) = QuickShortcut.parseList(json["shortcut"])
        settings.keepVideosDays = keepVideosDays(json["keepVideosDays"])
        settings.codec = json["codec"] as? String == "hevc" ? .hevc : .h264
        return settings
    }

    /// Absent or unreadable: the default. `0`, `null` or `"full"`: full size.
    /// The recorder refuses less than 64.
    static func maxSide(_ value: Any?) -> Int? {
        switch value {
        case nil: return defaultMaxSide
        case is NSNull: return nil
        case let text as String: return text == "full" ? nil : defaultMaxSide
        case let number as NSNumber where CFGetTypeID(number) != CFBooleanGetTypeID() && number.doubleValue == number.doubleValue.rounded():
            let n = number.intValue
            return n == 0 ? nil : n >= 64 ? n : defaultMaxSide
        default: return defaultMaxSide
        }
    }

    /// A positive number of days, fractions allowed. Anything else keeps every video.
    static func keepVideosDays(_ value: Any?) -> Double? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              number.doubleValue.isFinite, number.doubleValue > 0 else { return nil }
        return number.doubleValue
    }

    var encoding: TakeEncoding { TakeEncoding(codec: codec, keyframeSeconds: Self.keyframeSeconds) }

    func outputURL(now: Date = Date()) -> URL {
        let day = Self.defaultHome.appendingPathComponent(dayStamp(now), isDirectory: true)
        return recordingURL(in: folder ?? day, prefix: prefix, now: now)
    }

    /// `<defaultHome>/<yyyy-MM-dd>/<prefix><the same day>-<HHmmss>.mp4`, whatever the prefix, and
    /// numbered or not: a path only `outputURL` makes. It reads the name alone, so it holds for a
    /// video that has been deleted. A take in a folder the file names can't be told this way.
    static func namesQuickTake(_ url: URL) -> Bool {
        let home = url.deletingLastPathComponent().deletingLastPathComponent()
        return home.standardizedFileURL.path == defaultHome.standardizedFileURL.path
            && url.path.range(of: #"/(\d{4}-\d{2}-\d{2})/[^/]*\1-\d{6}(-\d+)?\.mp4$"#, options: .regularExpression) != nil
    }

    var payload: [String: Any] {
        var p: [String: Any] = ["enabled": enabled, "prefix": prefix, "folder": folder?.path ?? NSNull(),
                                "takesGoTo": folder?.path ?? Self.defaultHome.appendingPathComponent("<yyyy-MM-dd>").path]
        p["command"] = command ?? NSNull()
        p["maxSide"] = maxSide ?? NSNull()
        p["events"] = events
        p["paste"] = paste
        p["shortcut"] = shortcuts.map(\.text).joined(separator: ", ")
        p["keepVideosDays"] = keepVideosDays ?? NSNull()
        p["codec"] = codec.rawValue
        if !shortcutProblems.isEmpty { p["shortcutProblem"] = shortcutProblems.joined(separator: "; ") }
        return p
    }
}

/// How the recorder encodes a take that asks for more than its defaults (H.264, the
/// encoder's own ~1 s keyframes). Only quick takes do.
struct TakeEncoding: Equatable {
    enum Codec: String { case h264, hevc }
    var codec: Codec
    var keyframeSeconds: Int
}

/// `<folder>/<stem>.events.jsonl`, beside the take it describes.
func eventsSidecarURL(for video: URL) -> URL {
    video.deletingPathExtension().appendingPathExtension("events.jsonl")
}

/// `<folder>/<stem>.txt`: what the after-stop command printed for the take, kept after its video goes.
func transcriptURL(for video: URL) -> URL {
    video.deletingPathExtension().appendingPathExtension("txt")
}

/// Written whole or not at all, so a reader never sees half a transcript.
func writeTranscript(_ text: String, for video: URL) throws -> URL {
    let url = transcriptURL(for: video)
    try Data((text.hasSuffix("\n") ? text : text + "\n").utf8).write(to: url, options: .atomic)
    return url
}

/// A quick take whose transcript was written, handed to the retention ledger.
struct KeptTake: Equatable {
    var video: URL
    var transcript: URL
    var events: URL?
    var savedAt: Date
}

func desktopDirectory() -> URL {
    FileManager.default.urls(for: .desktopDirectory, in: .userDomainMask).first
        ?? URL(fileURLWithPath: NSHomeDirectory()).appendingPathComponent("Desktop")
}

/// Gregorian digits in local time whatever the user's calendar, so a take's day
/// folder and its name agree with each other and with every other Mac.
func takeStamp(_ format: String, _ date: Date) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.calendar = Calendar(identifier: .gregorian)
    formatter.timeZone = .current
    formatter.dateFormat = format
    return formatter.string(from: date)
}

func dayStamp(_ date: Date) -> String { takeStamp("yyyy-MM-dd", date) }

/// `<folder>/<prefix><yyyy-MM-dd-HHmmss>.mp4`, numbered past any file already there.
func recordingURL(in folder: URL, prefix: String, now: Date) -> URL {
    let stem = "\(prefix)\(takeStamp("yyyy-MM-dd-HHmmss", now))"
    var candidate = folder.appendingPathComponent("\(stem).mp4")
    var n = 2
    while FileManager.default.fileExists(atPath: candidate.path) {
        candidate = folder.appendingPathComponent("\(stem)-\(n).mp4")
        n += 1
    }
    return candidate
}

/// What a session does to the world outside its pill. The defaults do nothing,
/// so a probe or harness never writes the user's clipboard, plays a sound, posts
/// a keystroke or raises a prompt; the app installs the real ones at launch.
struct SessionEffects {
    enum Sound { case failed }
    var copy: (String) -> Void = { _ in }
    var play: (Sound) -> Void = { _ in }
    /// Moves a cancelled take to the Trash. Inert by default: a file is never
    /// moved unless the app installed `.live`.
    var trash: (URL) throws -> URL? = { _ in nil }
    /// Whether macOS lets this app post ⌘V. A read; never prompts.
    var canPaste: () -> Bool = { false }
    /// Posts ⌘V to the app in front; calls back with that app, or nil when nothing was posted.
    var paste: (@escaping (String?) -> Void) -> Void = { done in done(nil) }
    /// macOS's Accessibility prompt, and the flag that it was raised once already, whether
    /// for pasting or for a picked window that stayed behind others.
    var askToPaste: () -> Void = {}
    var askedToPaste: () -> Bool = { true }
    var markAskedToPaste: () -> Void = {}
    var frontmostIsSelf: () -> Bool = { false }
    var frontmostBundleId: () -> String? = { nil }
    /// Set for a copy that never pastes, with the reason the log gives.
    var pasteRefusal: String?
    /// Adds a quick take to the retention ledger. Inert by default, so a probe never
    /// writes the app's own ledger.
    var keep: (KeptTake) -> Void = { _ in }

    @MainActor static func live(pastes: Bool) -> SessionEffects {
        var effects = SessionEffects.basic
        guard pastes else {
            effects.pasteRefusal = "\(AppIdentity.current.name) never pastes"
            return effects
        }
        effects.canPaste = { AutoPaste.hasAccess }
        effects.paste = { done in AutoPaste.post(done: done) }
        effects.askToPaste = { AutoPaste.askForAccess() }
        effects.askedToPaste = { AutoPaste.asked }
        effects.markAskedToPaste = { AutoPaste.markAsked() }
        effects.frontmostIsSelf = { NSWorkspace.shared.frontmostApplication?.processIdentifier == getpid() }
        effects.frontmostBundleId = { NSWorkspace.shared.frontmostApplication?.bundleIdentifier }
        return effects
    }

    @MainActor private static let basic = SessionEffects(
        copy: { text in
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
        },
        play: { sound in
            switch sound {
            case .failed: NSSound.beep()
            }
        },
        trash: { url in
            var trashed: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
            return trashed as URL?
        }
    )
}

/// Runs the after-stop command for one saved take and decides what the
/// clipboard gets. Never writes the clipboard itself: the caller does, once.
@MainActor
final class AfterStopRunner {
    struct Outcome {
        var text: String
        var ok: Bool
        var detail: String
        /// What the command wrote to `WINDOWCLIP_RESULT`, if anything.
        var report = Report()
        /// Where the command already delivered the text, honoured only when it worked.
        var deliveredTo: String? { ok ? report.deliveredTo : nil }
    }

    /// The command may write one JSON object to the file named by `WINDOWCLIP_RESULT`:
    /// `{"delivered": "<where>"}` when it delivered the text itself, so it must not be
    /// pasted, and `{"note": "<line>"}` for the log. Anything else leaves the take as it was.
    struct Report: Equatable {
        var deliveredTo: String?
        var note: String?
        var problem: String?

        static let labelLimit = 60
        static let noteLimit = 300

        static func parse(_ data: Data) -> Report {
            if String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return Report() }
            guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                return Report(problem: "WINDOWCLIP_RESULT is not a JSON object; ignored")
            }
            var report = Report(note: oneLine(json["note"], limit: noteLimit))
            switch json["delivered"] {
            case nil, is NSNull: break
            case let label as String:
                report.deliveredTo = oneLine(label, limit: labelLimit)
                if report.deliveredTo == nil { report.problem = "WINDOWCLIP_RESULT's \"delivered\" is blank; ignored" }
            default:
                report.problem = "WINDOWCLIP_RESULT's \"delivered\" is not text; ignored"
            }
            return report
        }

        static func oneLine(_ value: Any?, limit: Int) -> String? {
            guard let text = value as? String else { return nil }
            let flat = text.split(whereSeparator: \.isNewline).joined(separator: " ").trimmingCharacters(in: .whitespaces)
            guard !flat.isEmpty else { return nil }
            return flat.count > limit ? String(flat.prefix(limit - 1)) + "…" : flat
        }

        var logLine: String? {
            let parts = [deliveredTo.map { "says it delivered the text to \($0)" }, note.map { "note: \($0)" }, problem].compactMap { $0 }
            return parts.isEmpty ? nil : parts.joined(separator: "; ")
        }
    }

    var timeout: TimeInterval = 300
    /// The probe swaps in a plain shell so it never reads the user's login files.
    var shell = AfterStopRunner.loginShell
    private(set) var running: Process?

    /// A GUI app's PATH is launchd's bare one, so the command goes through the
    /// user's login shell, which sets PATH the way their terminal has it. Only
    /// shells that take `-c script name arg` the POSIX way; anything else gets zsh.
    static var loginShell: String {
        let configured = ProcessInfo.processInfo.environment["SHELL"] ?? ""
        let posix: Set<String> = ["zsh", "bash", "sh", "ksh", "dash"]
        return posix.contains((configured as NSString).lastPathComponent) ? configured : "/bin/zsh"
    }

    func run(command: String?, video: URL, duration: TimeInterval, completion: @escaping (Outcome) -> Void) {
        guard let command, !command.trimmingCharacters(in: .whitespaces).isEmpty else {
            return completion(Outcome(text: video.path, ok: true, detail: "no command; copied the path"))
        }
        let task = Process()
        task.executableURL = URL(fileURLWithPath: shell)
        task.arguments = ["-l", "-c", "\(command) \"$1\"", "windowclip-after-stop", video.path]
        var env = ProcessInfo.processInfo.environment
        env["WINDOWCLIP_VIDEO"] = video.path
        env["WINDOWCLIP_DURATION"] = String(format: "%.2f", duration)
        let resultFile = Self.makeResultFile()
        if let resultFile { env["WINDOWCLIP_RESULT"] = resultFile.path }
        task.environment = env
        task.standardInput = FileHandle.nullDevice
        let stdout = Pipe()
        let stderr = Pipe()
        task.standardOutput = stdout
        task.standardError = stderr

        let errTail = TailBuffer(limit: 4096)
        stderr.fileHandleForReading.readabilityHandler = { fh in
            let chunk = fh.availableData
            if chunk.isEmpty { fh.readabilityHandler = nil } else { errTail.append(chunk) }
        }

        let started = Date()
        do {
            try task.run()
        } catch {
            stderr.fileHandleForReading.readabilityHandler = nil
            _ = Self.takeReport(resultFile)
            return completion(Self.fallback(video, reason: "could not start \(shell): \(error.localizedDescription)"))
        }
        running = task
        let pid = task.processIdentifier
        Log.write("quick", "after-stop: pid \(pid) running `\(command)` on \(video.lastPathComponent)")

        var timedOut = false
        let deadline = DispatchWorkItem { [weak self] in
            guard let self, let running = self.running, running.processIdentifier == pid, running.isRunning else { return }
            timedOut = true
            Log.write("quick", "after-stop: pid \(pid) still running after \(Int(self.timeout)) s, sending SIGTERM")
            running.terminate()
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + timeout, execute: deadline)

        let limit = timeout
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let out = stdout.fileHandleForReading.readDataToEndOfFile()
            task.waitUntilExit()
            let status = task.terminationStatus
            DispatchQueue.main.async { [weak self] in
                deadline.cancel()
                self?.running = nil
                let seconds = String(format: "%.1f", -started.timeIntervalSinceNow)
                let text = String(decoding: out, as: UTF8.self)
                let lastErr = errTail.lastLine()
                let report = Self.takeReport(resultFile)
                var outcome: Outcome
                if timedOut {
                    outcome = Self.fallback(video, reason: "after-stop command timed out after \(Int(limit)) s")
                } else if status != 0 {
                    outcome = Self.fallback(video, reason: "after-stop command exited \(status)" + (lastErr.map { ": \($0)" } ?? ""))
                } else if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    outcome = Self.fallback(video, reason: "after-stop command printed nothing" + (lastErr.map { ": \($0)" } ?? ""))
                } else {
                    let copied = Self.trimmingTrailingNewlines(text)
                    outcome = Outcome(text: copied, ok: true, detail: "copied \(copied.utf8.count) bytes")
                }
                outcome.report = report
                Log.write("quick", "after-stop: pid \(pid) exit \(status) in \(seconds) s; \(outcome.detail)"
                    + (report.logLine.map { "; \($0)" } ?? ""))
                completion(outcome)
            }
        }
    }

    /// Ends the running command, if any. Its completion still runs, once.
    func cancel() {
        guard let running, running.isRunning else { return }
        Log.write("quick", "after-stop: pid \(running.processIdentifier) cancelled, sending SIGTERM")
        running.terminate()
    }

    static func trimmingTrailingNewlines(_ text: String) -> String {
        var trimmed = Substring(text)
        while let last = trimmed.last, last.isNewline { trimmed = trimmed.dropLast() }
        return String(trimmed)
    }

    /// An empty file only the command and this app know about, made fresh for each run.
    static func makeResultFile() -> URL? {
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("\(AppIdentity.current.slug)-after-stop-\(UUID().uuidString).json")
        return FileManager.default.createFile(atPath: url.path, contents: nil, attributes: [.posixPermissions: 0o600]) ? url : nil
    }

    /// Reads what the command left in its result file, then removes the file this app made.
    static func takeReport(_ url: URL?) -> Report {
        guard let url else { return Report() }
        defer { try? FileManager.default.removeItem(at: url) }
        guard let data = try? Data(contentsOf: url) else { return Report() }
        guard data.count <= 64 * 1024 else { return Report(problem: "WINDOWCLIP_RESULT is over 64 KB; ignored") }
        return Report.parse(data)
    }

    static func fallback(_ video: URL, reason: String) -> Outcome {
        Outcome(text: "\(video.path)\n(\(reason))", ok: false, detail: reason)
    }
}

/// The last few KB of a stream, appended from a reader thread.
final class TailBuffer: @unchecked Sendable {
    private let lock = NSLock()
    private var data = Data()
    private let limit: Int

    init(limit: Int) { self.limit = limit }

    func append(_ chunk: Data) {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        if data.count > limit { data = data.suffix(limit) }
    }

    func lastLine() -> String? {
        lock.lock(); defer { lock.unlock() }
        let lines = String(decoding: data, as: UTF8.self).split(whereSeparator: \.isNewline)
        return lines.last.map(String.init)
    }
}

import Foundation

/// What a quick take did to the outside world, captured instead of the user's
/// clipboard and speakers. `order` is copies, sounds, pastes and asks as they happened.
@MainActor final class QuickSink {
    var copies: [String] = []
    var sounds: [String] = []
    var order: [String] = []
    var access = false
    var asked = true
    var front = false
    var effects: SessionEffects {
        var e = SessionEffects(copy: { [weak self] in self?.copies.append($0); self?.order.append("copy") },
                               play: { [weak self] in self?.sounds.append("\($0)"); self?.order.append("sound:\($0)") })
        e.canPaste = { [weak self] in self?.access ?? false }
        e.paste = { [weak self] done in self?.order.append("paste"); done("com.probe.front") }
        e.askToPaste = { [weak self] in self?.order.append("ask") }
        e.askedToPaste = { [weak self] in self?.asked ?? true }
        e.markAskedToPaste = { [weak self] in self?.asked = true }
        e.frontmostIsSelf = { [weak self] in self?.front ?? false }
        return e
    }
}

/// A shell that drops the runner's `-l`, so no probe reads the user's login files.
func plainShell(_ scratch: String) -> String {
    let path = "\(scratch)/plain-shell"
    try? "#!/bin/sh\nshift\nexec /bin/sh \"$@\"\n".write(toFile: path, atomically: true, encoding: .utf8)
    chmod(path, 0o755)
    return path
}

/// Stands in for `feedbacknotes transcript`: `Screen recording <~path> (m:ss).`,
/// then paragraphs, then trailing newlines the runner must trim.
func standInCommand(_ scratch: String) -> String {
    let path = "\(scratch)/after-stop-stand-in"
    let script = #"""
        #!/bin/sh
        p="$1"
        case "$p" in "$HOME"/*) p="~${p#"$HOME"}" ;; esac
        s=$(printf '%.0f' "$WINDOWCLIP_DURATION")
        printf 'Screen recording %s (%d:%02d).\n\nhello there\n\nand a second paragraph\n\n\r\n' "$p" $((s / 60)) $((s % 60))

        """#
    try? script.write(toFile: path, atomically: true, encoding: .utf8)
    chmod(path, 0o755)
    return path
}

@MainActor func quickSetup(_ s: SessionController, scratch: String, command: @escaping () -> String?) -> QuickSink {
    let sink = QuickSink()
    s.effects = sink.effects
    s.afterStop.shell = plainShell(scratch)
    s.quickDisplay = { CapturableDisplay(id: 7, name: "Probe Display", isMain: true, sizeInPoints: CGSize(width: 1920, height: 1080)) }
    let folder = URL(fileURLWithPath: "\(scratch)/quick", isDirectory: true)
    s.quickSettings = { QuickRecordSettings(enabled: true, folder: folder, prefix: "feedback-", command: command()) }
    return sink
}

/// Stands in for a command that delivers the text somewhere itself: writes `report`
/// to `$WINDOWCLIP_RESULT`, notes that file's path in `<scratch>/result-path`, prints a
/// line, and exits `status`.
func reportingCommand(_ scratch: String, report: String, status: Int = 0) -> String {
    let path = "\(scratch)/after-stop-reporter-\(abs(report.hashValue))-\(status)"
    try? report.write(toFile: "\(path).json", atomically: true, encoding: .utf8)
    let script = """
        #!/bin/sh
        printf '%s' "$WINDOWCLIP_RESULT" > '\(scratch)/result-path'
        [ -n "$WINDOWCLIP_RESULT" ] && cat '\(path).json' > "$WINDOWCLIP_RESULT"
        printf 'Screen recording, delivered elsewhere\\n\\nhello there\\n'
        exit \(status)

        """
    try? script.write(toFile: path, atomically: true, encoding: .utf8)
    chmod(path, 0o755)
    return path
}

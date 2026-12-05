import Foundation

/// What a quick take did to the outside world, captured instead of the user's
/// clipboard and speakers.
@MainActor final class QuickSink {
    var copies: [String] = []
    var sounds: [String] = []
    var effects: SessionEffects {
        SessionEffects(copy: { [weak self] in self?.copies.append($0) },
                       play: { [weak self] in self?.sounds.append("\($0)") })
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

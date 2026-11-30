import Foundation

// ⌘⇧; through the real Recorder.swift: capture arms after the press (no
// countdown to hide it in), the take starts when it does, and the saved file
// is the one the clipboard names.
@MainActor func quickCasesB(_ s: SessionController, scratch: String) {
    let fm = FileManager.default
    let sink = quickSetup(s, scratch: scratch, command: { standInCommand(scratch) })
    setenv("STANDIN_ARM_DELAY", "0.6", 1)
    defer { unsetenv("STANDIN_ARM_DELAY") }

    s.quickToggle()
    let waiting = s.phase
    pump(0.3)
    let stillWaiting = s.phase
    pump(0.9)
    check("quick take waits for capture to arm, then records", waiting == .countdown && stillWaiting == .countdown
            && s.phase == .recording && sink.sounds == ["started"],
          "at press=\(s.describe(waiting)) 0.3s=\(s.describe(stillWaiting)) 1.2s=\(s.describe(s.phase)) sounds=\(sink.sounds)")

    pump(0.5); s.quickToggle(); pump(2.0)
    let made = ((try? fm.contentsOfDirectory(atPath: "\(scratch)/quick")) ?? []).filter { $0.hasPrefix("feedback-") }
    let file = made.first.map { "\(scratch)/quick/\($0)" } ?? "<none>"
    let body = (try? String(contentsOfFile: file, encoding: .utf8)) ?? "<missing>"
    check("quick take saved under its prefix", made.count == 1 && body.hasPrefix("take"), "\(made) = \(body.trimmingCharacters(in: .newlines))")
    check("clipboard names the saved file, once", sink.copies.count == 1
            && sink.copies.first?.hasPrefix("Video feedback: \(file) (") == true && sink.sounds == ["started", "ready"],
          "\(sink.copies.map { $0.debugDescription }) sounds=\(sink.sounds)")
    pump(4.7)
}

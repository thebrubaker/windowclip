import Foundation

// ⌘⇧; through the real Recorder.swift: capture arms after the press (no
// countdown to hide it in), the take starts when it does, and the saved file
// is the one the clipboard names.
@MainActor func quickCasesB(_ s: SessionController, scratch: String) {
    let fm = FileManager.default
    let sink = quickSetup(s, scratch: scratch, command: { standInCommand(scratch) })
    setenv("STANDIN_ARM_DELAY", "0.6", 1)
    // As if the app had been launched with it: no take may inherit a size.
    setenv("RECORDER_MAX_SIDE", "999", 1)
    defer { unsetenv("STANDIN_ARM_DELAY"); unsetenv("RECORDER_MAX_SIDE") }

    s.quickToggle()
    let waiting = s.phase
    pump(0.3)
    let stillWaiting = s.phase
    pump(0.9)
    check("quick take waits for capture to arm, then records", waiting == .countdown && stillWaiting == .countdown
            && s.phase == .recording && sink.sounds == ["started"],
          "at press=\(s.describe(waiting)) 0.3s=\(s.describe(stillWaiting)) 1.2s=\(s.describe(s.phase)) sounds=\(sink.sounds)")

    pump(0.5); s.quickToggle(); pump(2.0)
    let made = ((try? fm.contentsOfDirectory(atPath: "\(scratch)/quick")) ?? []).filter { $0.hasPrefix("feedback-") && $0.hasSuffix(".mp4") }
    let file = made.first.map { "\(scratch)/quick/\($0)" } ?? "<none>"
    let body = (try? String(contentsOfFile: file, encoding: .utf8)) ?? "<missing>"
    check("quick take saved under its prefix", made.count == 1 && body.hasPrefix("take"), "\(made) = \(body.trimmingCharacters(in: .newlines))")
    check("quick take's recorder gets RECORDER_MAX_SIDE=1920", body.contains("max=1920"), body.trimmingCharacters(in: .newlines))
    check("clipboard names the saved file, once", sink.copies.count == 1
            && sink.copies.first?.hasPrefix("Video feedback: \(file) (") == true && sink.sounds == ["started", "ready"],
          "\(sink.copies.map { $0.debugDescription }) sounds=\(sink.sounds)")
    pump(4.7)

    let plain = URL(fileURLWithPath: "\(scratch)/after-quick.mp4")
    startWindowTake(s, CapturableWindow(id: 5583, app: "Onlook"), source: .agent(label: "Claude"), output: plain) { _ in }
    pump(3.6); s.requestStop { _ in }; pump(1.0)
    let plainBody = (try? String(contentsOf: plain, encoding: .utf8)) ?? "<missing>"
    check("the next ordinary take's recorder gets no RECORDER_MAX_SIDE, even one the app inherited", plainBody.contains("max=none"),
          plainBody.trimmingCharacters(in: .newlines))
    pump(4.0)
}

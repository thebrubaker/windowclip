import Foundation

// A quick take holds Esc; two presses within 1.5 s cancel it: saved by the
// recorder as usual, then trashed, with no clipboard, sound or recents entry.
@MainActor func escCasesB(_ s: SessionController, pill: PillController, scratch: String) {
    let sink = quickSetup(s, scratch: scratch, command: { nil })
    var trashed: [String] = []
    s.effects.trash = { url in if url.pathExtension == "mp4" { trashed.append(url.path) }; return nil }
    let keys = HotkeyManager.shared
    let fm = FileManager.default
    let folder = URL(fileURLWithPath: "\(scratch)/quick", isDirectory: true)
    func takes() -> Set<String> {
        Set(((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("feedback-") && $0.hasSuffix(".mp4") }.map { "\(folder.path)/\($0)" })
    }
    setenv("STANDIN_ARM_DELAY", "0.6", 1)
    defer { unsetenv("STANDIN_ARM_DELAY") }
    let recents0 = RecentRecordings.shared.saved.count

    var before = takes()
    s.quickToggle(); pump(1.2)
    let held = keys.held.contains(.escape)
    s.escape()
    let armed = pill.escapeArmed, recording = s.phase == .recording
    check("a quick take holds Esc, and one press only asks for the second", held && armed && recording,
          "held=\(held) armed=\(armed) phase=\(s.describe(s.phase))")
    s.escape(); pump(1.5)
    let cancelled = takes().subtracting(before)
    check("double Esc while recording: saved, then trashed; no clipboard, no sound, no recents, Esc released",
          cancelled.count == 1 && trashed == Array(cancelled) && sink.copies.isEmpty && sink.sounds == ["started"]
            && RecentRecordings.shared.saved.count == recents0 && s.phase == .idle && !keys.held.contains(.escape),
          "new=\(cancelled.count) trashed=\(trashed.count) copies=\(sink.copies.count) sounds=\(sink.sounds) "
            + "recents+\(RecentRecordings.shared.saved.count - recents0) phase=\(s.describe(s.phase)) esc=\(keys.held.contains(.escape))")

    s.quickToggle(); pump(1.2)
    s.escape(); pump(1.7)
    let disarmed = !pill.escapeArmed
    s.escape(); pump(0.3)
    let survived = s.phase == .recording
    s.quickToggle(); pump(2.0)
    check("Esc presses 1.7 s apart don't cancel; the take saves, copies and enters recents",
          disarmed && survived && trashed.count == 1 && sink.copies.count == 1
            && RecentRecordings.shared.saved.count == recents0 + 1 && !keys.held.contains(.escape),
          "disarmed=\(disarmed) survived=\(survived) trashed=\(trashed.count) copies=\(sink.copies.count) "
            + "recents+\(RecentRecordings.shared.saved.count - recents0)")
    pump(4.7)

    let slow = "\(scratch)/slow-after-stop"
    try? "#!/bin/sh\nexec sleep 30\n".write(toFile: slow, atomically: true, encoding: .utf8)
    chmod(slow, 0o755)
    s.quickSettings = { QuickRecordSettings(enabled: true, folder: folder, prefix: "feedback-", command: slow) }
    before = takes()
    s.quickToggle(); pump(1.2); s.quickToggle(); pump(1.0)
    let transcribing = s.afterStop.running != nil && keys.held.contains(.escape) && s.phase == .saved
    s.escape(); s.escape(); pump(1.0)
    let made = takes().subtracting(before)
    check("double Esc during Transcribing ends the command; nothing copied, the take trashed, not in recents",
          transcribing && s.afterStop.running == nil && sink.copies.count == 1 && trashed.count == 2
            && made.count == 1 && trashed.last == made.first && RecentRecordings.shared.saved.count == recents0 + 1
            && s.phase == .idle && !keys.held.contains(.escape),
          "transcribing=\(transcribing) running=\(s.afterStop.running != nil) copies=\(sink.copies.count) trashed=\(trashed.count) "
            + "recents+\(RecentRecordings.shared.saved.count - recents0) phase=\(s.describe(s.phase))")

    let display = CapturableDisplay(id: 7, name: "Probe Display", isMain: true, sizeInPoints: CGSize(width: 1920, height: 1080))
    s.start(target: .display(display), output: URL(fileURLWithPath: "\(scratch)/display.mp4")) { _ in }
    pump(0.5)
    let displayHolds = keys.held.contains(.escape)
    s.requestStop { _ in }; pump(1.0)
    check("an ordinary display take still leaves Esc to the app", !displayHolds, "held=\(displayHolds)")
}

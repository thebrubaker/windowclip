import Foundation

// Retention's hook in finishQuick: a take whose after-stop command worked gets
// `<stem>.txt` (what was copied) and one `SessionEffects.keep` call; a cancel,
// a failed command or no command gets neither, so its video is never deleted.
@MainActor func retentionCasesB(_ s: SessionController, scratch: String) {
    let fm = FileManager.default
    let folder = URL(fileURLWithPath: "\(scratch)/quick", isDirectory: true)
    let sink = quickSetup(s, scratch: scratch, command: { standInCommand(scratch) })
    var kept: [KeptTake] = []
    s.effects.keep = { kept.append($0) }
    s.effects.trash = { _ in nil }
    setenv("STANDIN_ARM_DELAY", "0.6", 1)
    defer { unsetenv("STANDIN_ARM_DELAY") }
    func takes() -> Set<String> {
        Set(((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasPrefix("feedback-") && $0.hasSuffix(".mp4") }.map { "\(folder.path)/\($0)" })
    }
    func newTake(_ before: Set<String>) -> URL? { takes().subtracting(before).first.map { URL(fileURLWithPath: $0) } }
    func transcript(_ video: URL?) -> String? {
        video.flatMap { try? String(contentsOf: transcriptURL(for: $0), encoding: .utf8) }
    }
    func useCommand(_ command: String?) {
        s.quickSettings = { QuickRecordSettings(enabled: true, folder: folder, prefix: "feedback-", command: command) }
    }

    var before = takes()
    s.quickToggle(); pump(1.2); s.quickToggle(); pump(2.0)
    let video = newTake(before)
    let text = transcript(video)
    let k = kept.first
    check("a transcribed quick take gets <stem>.txt with what was copied, and one ledger call naming both",
          video != nil && sink.copies.count == 1 && text == sink.copies[0] + "\n" && kept.count == 1
            && k?.video.path == video?.path && k?.transcript == video.map(transcriptURL(for:))
            && k?.events == video.map(eventsSidecarURL(for:)).flatMap { fm.fileExists(atPath: $0.path) ? $0 : nil },
          "video=\(video?.lastPathComponent ?? "none") txt=\(text.map { "\($0.count) chars" } ?? "none") copies=\(sink.copies.count) "
            + "kept=\(kept.map { "\($0.video.lastPathComponent)+\($0.transcript.lastPathComponent)+\($0.events?.lastPathComponent ?? "no events")" })")
    pump(4.7)

    let slow = "\(scratch)/slow-retention-after-stop"
    try? "#!/bin/sh\nexec sleep 30\n".write(toFile: slow, atomically: true, encoding: .utf8)
    chmod(slow, 0o755)
    useCommand(slow)
    before = takes()
    s.quickToggle(); pump(1.2); s.quickToggle(); pump(1.0)
    let transcribing = s.afterStop.running != nil
    s.escape(); s.escape(); pump(1.0)
    let cancelled = newTake(before)
    check("a take cancelled during Transcribing gets no transcript and no ledger call",
          transcribing && cancelled != nil && transcript(cancelled) == nil && kept.count == 1,
          "transcribing=\(transcribing) video=\(cancelled?.lastPathComponent ?? "none") txt=\(transcript(cancelled) != nil) kept=\(kept.count)")
    pump(4.7)

    let failing = "\(scratch)/failing-after-stop"
    try? "#!/bin/sh\necho 'half a transcript'\nexit 3\n".write(toFile: failing, atomically: true, encoding: .utf8)
    chmod(failing, 0o755)
    useCommand(failing)
    before = takes()
    let copies0 = sink.copies.count
    s.quickToggle(); pump(1.2); s.quickToggle(); pump(2.0)
    let failed = newTake(before)
    check("a take whose command failed gets no transcript and no ledger call (its video stays)",
          failed != nil && sink.copies.count == copies0 + 1 && transcript(failed) == nil && kept.count == 1,
          "video=\(failed?.lastPathComponent ?? "none") copies+\(sink.copies.count - copies0) txt=\(transcript(failed) != nil) kept=\(kept.count)")
    pump(4.7)

    useCommand(nil)
    before = takes()
    s.quickToggle(); pump(1.2); s.quickToggle(); pump(2.0)
    let plain = newTake(before)
    check("a take with no command gets no transcript and no ledger call",
          plain != nil && transcript(plain) == nil && kept.count == 1,
          "video=\(plain?.lastPathComponent ?? "none") txt=\(transcript(plain) != nil) kept=\(kept.count)")
    pump(4.7)
}

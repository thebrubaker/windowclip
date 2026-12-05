import Foundation

// Through the real Recorder.swift: a quick take with no folder lands in today's
// folder under the home, its events sidecar beside it.
@MainActor func homeCasesB(_ s: SessionController, scratch: String) {
    let fm = FileManager.default
    _ = quickSetup(s, scratch: scratch, command: { nil })
    s.quickSettings = { QuickRecordSettings(enabled: true) }
    setenv("STANDIN_ARM_DELAY", "0.2", 1)
    setenv("RECORDER_EVENTS", "1", 1)
    defer { unsetenv("STANDIN_ARM_DELAY"); unsetenv("RECORDER_EVENTS") }
    s.quickToggle(); pump(0.8); s.quickToggle(); pump(1.5)
    let day = QuickRecordSettings.defaultHome.appendingPathComponent(dayStamp(Date())).path
    let names = ((try? fm.contentsOfDirectory(atPath: day)) ?? []).sorted()
    let video = names.first { $0.hasPrefix("recording-") && $0.hasSuffix(".mp4") }
    let sidecar = video.map { $0.replacingOccurrences(of: ".mp4", with: ".events.jsonl") }
    check("no folder: the take and its events sidecar land together in today's folder",
          video != nil && sidecar.map(names.contains) == true, "\(day): \(names)")
    pump(4.7)
}

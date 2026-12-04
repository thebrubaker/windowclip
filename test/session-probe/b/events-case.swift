import AppKit

// The events sidecar through the real Recorder.swift: a quick take's recorder
// gets RECORDER_EVENTS and a stdin pipe; no other take does, even one whose app
// inherited the variable; `"events": false` turns it off; a cancel trashes the
// sidecar with the take.
@MainActor func eventsCasesB(_ s: SessionController, scratch: String) {
    let fm = FileManager.default
    let folder = URL(fileURLWithPath: "\(scratch)/events", isDirectory: true)
    _ = quickSetup(s, scratch: scratch, command: { nil })
    var settings = QuickRecordSettings(enabled: true, folder: folder, prefix: "feedback-", command: nil)
    s.quickSettings = { settings }
    setenv("STANDIN_ARM_DELAY", "0.2", 1)
    setenv("RECORDER_EVENTS", "1", 1)
    defer { unsetenv("STANDIN_ARM_DELAY"); unsetenv("RECORDER_EVENTS") }
    func videos() -> Set<String> {
        Set(((try? fm.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".mp4") })
    }
    func body(_ name: String) -> String {
        ((try? String(contentsOfFile: "\(folder.path)/\(name)", encoding: .utf8)) ?? "<missing>").trimmingCharacters(in: .newlines)
    }
    func sidecar(_ video: String) -> String { video.replacingOccurrences(of: ".mp4", with: ".events.jsonl") }

    var before = videos()
    s.quickToggle(); pump(0.8); s.quickToggle(); pump(1.5)
    let quick = videos().subtracting(before).first ?? "<none>"
    check("a quick take's recorder gets RECORDER_EVENTS=1 and a stdin pipe, and its sidecar lands beside it",
          body(quick).contains("events=1 stdin=pipe") && fm.fileExists(atPath: "\(folder.path)/\(sidecar(quick))"),
          "\(quick) = \(body(quick)); sidecar \(fm.fileExists(atPath: "\(folder.path)/\(sidecar(quick))") ? "present" : "missing")")
    pump(4.7)

    let plain = folder.appendingPathComponent("plain.mp4")
    startWindowTake(s, CapturableWindow(id: 5584, app: "Onlook"), source: .agent(label: "Claude"), output: plain) { _ in }
    pump(3.6); s.requestStop { _ in }; pump(1.0)
    check("the next ordinary take gets no RECORDER_EVENTS, though the app's own env has it, and no sidecar",
          body("plain.mp4").contains("events=none") && !fm.fileExists(atPath: "\(folder.path)/plain.events.jsonl"),
          body("plain.mp4"))
    pump(4.0)

    settings.events = false
    before = videos()
    s.quickToggle(); pump(0.8); s.quickToggle(); pump(1.5)
    let off = videos().subtracting(before).first ?? "<none>"
    check("\"events\": false: the quick take gets no RECORDER_EVENTS and no sidecar",
          body(off).contains("events=none") && !fm.fileExists(atPath: "\(folder.path)/\(sidecar(off))"), "\(off) = \(body(off))")
    pump(4.7)

    settings.events = true
    var trashed: [String] = []
    s.effects.trash = { url in trashed.append(url.lastPathComponent); return nil }
    before = videos()
    s.quickToggle(); pump(0.8); s.escape(); s.escape(); pump(1.5)
    let cancelled = videos().subtracting(before).first ?? "<none>"
    check("a double-Esc cancel trashes the take and its sidecar", Set(trashed) == [cancelled, sidecar(cancelled)],
          "made \(cancelled), trashed \(trashed)")
    pump(1.0)

    let file = "\(scratch)/events-settings.json"
    func eventsSetting(_ json: String) -> Bool {
        try? Data(json.utf8).write(to: URL(fileURLWithPath: file))
        return QuickRecordSettings.load(from: URL(fileURLWithPath: file)).events
    }
    let parsed = [eventsSetting(#"{"enabled": true}"#), eventsSetting(#"{"events": false}"#), eventsSetting(#"{"events": true}"#),
                  eventsSetting(#"{"events": "no"}"#)]
    check("quick-record.json events: on when absent, false turns it off, junk is the default",
          parsed == [true, false, true, true] && QuickRecordSettings().payload["events"] as? Bool == true, "\(parsed)")

    let lines = [
        EventForwarder.line(type: .leftMouseDown, timestamp: 12.5, location: CGPoint(x: 100, y: 200.25), clickCount: 2),
        EventForwarder.line(type: .rightMouseUp, timestamp: 12.75, location: CGPoint(x: -5, y: 3), clickCount: 0),
        EventForwarder.line(type: .scrollWheel, timestamp: 13, location: CGPoint(x: 1, y: 2), clickCount: 0),
        EventForwarder.line(type: .keyDown, timestamp: 13, location: .zero, clickCount: 0),
    ]
    check("the forwarder writes the recorder's line format, and never a key",
          lines == ["down 12.500000 100.00 200.25 left 2", "up 12.750000 -5.00 3.00 right", "scroll 13.000000 1.00 2.00", nil],
          "\(lines.map { $0 ?? "nil" })")
}

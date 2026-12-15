import Foundation

// ⌘⇧; (DIG-2822): a whole-display take with no countdown; one clipboard write
// and one sound after it's saved; nothing of it reaches the next ⌥⌘R take.
@MainActor func quickCases(_ s: SessionController, _ pill: PillController, _ w: CapturableWindow, scratch: String) {
    let file = URL(fileURLWithPath: "\(scratch)/quick-record.json")
    try? Data(#"{"enabled": true, "folder": "~/Scratch/x", "prefix": "feedback-", "command": null}"#.utf8).write(to: file)
    let loaded = QuickRecordSettings.load(from: file)
    let missing = QuickRecordSettings.load(from: URL(fileURLWithPath: "\(scratch)/none.json"))
    check("quick-record.json as the CLI writes it", loaded.enabled && loaded.prefix == "feedback-" && loaded.command == nil
            && loaded.folder?.path == NSHomeDirectory() + "/Scratch/x" && !missing.enabled,
          "loaded=\(loaded.payload) missing.enabled=\(missing.enabled)")

    func maxSide(_ json: String) -> Int? {
        try? Data(json.utf8).write(to: file)
        return QuickRecordSettings.load(from: file).maxSide
    }
    let sides = [loaded.maxSide, missing.maxSide, maxSide(#"{"maxSide": 1280}"#), maxSide(#"{"maxSide": 0}"#),
                 maxSide(#"{"maxSide": null}"#), maxSide(#"{"maxSide": "full"}"#), maxSide(#"{"maxSide": 10}"#),
                 maxSide(#"{"maxSide": true}"#)]
    check("quick-record.json maxSide: default 1920; a number; 0, null or \"full\" is full size; junk is the default",
          sides == [1920, 1920, 1280, nil, nil, nil, 1920, 1920], "\(sides.map { $0.map(String.init) ?? "full" })")

    func codec(_ json: String) -> String {
        try? Data(json.utf8).write(to: file)
        return QuickRecordSettings.load(from: file).encoding.codec.rawValue
    }
    let codecs = [loaded.encoding.codec.rawValue, missing.encoding.codec.rawValue, codec(#"{"codec": "hevc"}"#),
                  codec(#"{"codec": "h264"}"#), codec(#"{"codec": "HEVC"}"#), codec(#"{"codec": true}"#)]
    check("quick-record.json codec: h264 unless it says \"hevc\"; keyframes every 10 s either way",
          codecs == ["h264", "h264", "hevc", "h264", "h264", "h264"] && loaded.encoding.keyframeSeconds == 10,
          "\(codecs) keyframe=\(loaded.encoding.keyframeSeconds)")

    var command: String? = standInCommand(scratch)
    let sink = quickSetup(s, scratch: scratch, command: { command })
    let folder = "\(scratch)/quick/"

    let statesBefore = pill.states.count
    s.quickToggle()
    let take = Recorder.prepares.last!
    let shown = Array(pill.states[statesBefore...])
    check("quick take starts with no countdown", s.phase == .recording && shown.first == "starting" && !shown.contains("countdown"),
          "phase=\(s.describe(s.phase)) pill=\(shown)")
    check("quick take records the display to the quick folder",
          Recorder.targets.last == "display:7" && take.output.hasPrefix(folder + "feedback-") && take.background == "<none>"
            && pill.shownEscapeHints.last == false,
          "target=\(Recorder.targets.last ?? "-") output=\(take.output) bg=\(take.background)")
    check("quick take asks for the smaller size", Recorder.maxSides.last == .some(1920), "\(Recorder.maxSides.last.map { "\($0.map(String.init) ?? "nil")" } ?? "-")")
    check("quick take asks for H.264 with a keyframe every 10 s",
          Recorder.encodings.last == .some(TakeEncoding(codec: .h264, keyframeSeconds: 10)), "\(Recorder.encodings.last.map { "\($0.map { "\($0)" } ?? "nil")" } ?? "-")")
    check("no sound when capture goes live: the pill shows it", sink.sounds.isEmpty, "\(sink.sounds)")

    pump(0.5); s.quickToggle(); pump(1.5)
    let expected = "Screen recording \(take.output) (0:03).\n\nhello there\n\nand a second paragraph"
    check("clipboard gets the command's output once, trailing newlines trimmed", sink.copies == [expected],
          sink.copies.map { $0.debugDescription }.joined(separator: " | "))
    check("no sound when the clipboard is ready", sink.sounds.isEmpty, "\(sink.sounds)")
    check("pill: transcribing, then copied", pill.states.suffix(2) == ["finishing:Transcribing…", "done:Copied"],
          "\(pill.states.suffix(4))")
    pump(4.7)

    hotkeyTake(s, w)
    let after = Recorder.prepares.last!
    check("hotkey take after a quick take is a plain one",
          Recorder.targets.last == "\(w.id)" && after.output == Recorder.defaultPath && after.background == "/bg/1B.png"
            && pill.shownEscapeHints.last == true && sink.copies.count == 1 && sink.sounds.isEmpty
            && Recorder.maxSides.last == .some(nil) && Recorder.encodings.last == .some(nil),
          "target=\(Recorder.targets.last ?? "-") output=\(after.output) bg=\(after.background) copies=\(sink.copies.count)"
            + " maxSide=\(Recorder.maxSides.last.map { "\($0.map(String.init) ?? "nil")" } ?? "-")"
            + " encoding=\(Recorder.encodings.last.map { "\($0.map { "\($0)" } ?? "nil")" } ?? "-")")

    func quickTake(_ label: String, _ cmd: String?, stopWith stop: (() -> Void)? = nil) -> (output: String, copy: String?, sound: String?) {
        command = cmd
        let copies = sink.copies.count, sounds = sink.sounds.count
        if let stop { s.quickToggle(); pump(0.3); stop() } else { s.quickToggle(); pump(0.3); s.quickToggle() }
        pump(1.5)
        let output = Recorder.prepares.last!.output
        let copy = sink.copies.count == copies + 1 ? sink.copies.last : nil
        let sound = sink.sounds.count > sounds ? sink.sounds[sounds...].joined(separator: ",") : nil
        pump(4.7)
        return (output, copy, sound)
    }

    let failing = quickTake("failing", "sh -c 'echo boom >&2; exit 3'")
    check("failing command: path plus the reason", failing.copy == "\(failing.output)\n(after-stop command exited 3: boom)"
            && failing.sound == "failed", "\(failing.copy.debugDescription) sound=\(failing.sound ?? "-")")

    let silent = quickTake("silent", "true")
    check("command that prints nothing: path plus the reason",
          silent.copy == "\(silent.output)\n(after-stop command printed nothing)" && silent.sound == "failed",
          "\(silent.copy.debugDescription) sound=\(silent.sound ?? "-")")

    let plain = quickTake("plain", nil)
    check("no command: the path", plain.copy == plain.output && plain.sound == nil,
          "\(plain.copy.debugDescription) sound=\(plain.sound ?? "-")")

    let viaToggle = quickTake("toggle", standInCommand(scratch), stopWith: { s.toggle() })
    check("⌥⌘R stops a quick take and the after-stop step still runs",
          viaToggle.copy?.hasPrefix("Screen recording \(viaToggle.output) (") == true, "\(viaToggle.copy.debugDescription)")

    // A new quick take while the last one is still transcribing: the late result
    // reaches the clipboard once and leaves the live take's pill alone.
    command = "sh -c 'sleep 1; echo late'"
    let copies = sink.copies.count
    s.quickToggle(); pump(0.3); s.quickToggle(); pump(0.3)
    s.quickToggle()
    let second = s.phase
    pump(1.5)
    check("a new take while the last one transcribes", second == .recording && s.phase == .recording
            && sink.copies.count == copies + 1 && sink.copies.last == "late" && pill.states.last == "recording",
          "phase=\(s.describe(s.phase)) copies=\(sink.copies.suffix(1)) pill=\(pill.states.suffix(3))")
    command = nil
    s.quickToggle(); pump(1.0); pump(4.7)

    var replies: [[String: Any]] = []
    let prod = DevCommands.handle(ControlRequest(command: "quick", body: ["command": "quick"]), session: s, identity: .prod,
                                  window: { _ in nil }, respond: { replies.append($0) })
    check("prod identity ignores the quick socket command", !prod && s.phase == .idle && replies.isEmpty,
          "handled=\(prod) phase=\(s.describe(s.phase))")
}

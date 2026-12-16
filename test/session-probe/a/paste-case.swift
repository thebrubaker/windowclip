import Foundation

// Auto-paste after a quick take: ⌘V only once the text is on the clipboard, only
// when the take wanted it, worked and is still the newest, and only with
// Accessibility; without it macOS is asked once, after the copy.
func logLines() -> [String] {
    Log.flush()
    return ((try? String(contentsOf: Log.fileURL, encoding: .utf8)) ?? "").split(separator: "\n").map(String.init)
}

@MainActor func pasteCases(_ s: SessionController, _ pill: PillController, _ w: CapturableWindow, scratch: String) {
    var command: String? = standInCommand(scratch)
    var paste = true
    let sink = QuickSink()
    s.effects = sink.effects
    s.afterStop.shell = plainShell(scratch)
    s.quickDisplay = { CapturableDisplay(id: 7, name: "Probe Display", isMain: true, sizeInPoints: CGSize(width: 1920, height: 1080)) }
    let folder = URL(fileURLWithPath: "\(scratch)/paste", isDirectory: true)
    s.quickSettings = { var q = QuickRecordSettings(enabled: true, folder: folder, prefix: "feedback-", command: command); q.paste = paste; return q }

    func take(_ stop: (() -> Void)? = nil) -> [String] {
        let start = sink.order.count
        s.quickToggle(); pump(0.3)
        if let stop { stop() } else { s.quickToggle() }
        pump(1.5)
        let did = Array(sink.order[start...])
        pump(4.7)
        return did
    }

    sink.access = true
    var did = take()
    check("with Accessibility: copied, then pasted, once", did == ["copy", "paste"] && pill.states.last == "done:Pasted",
          "\(did) pill=\(pill.states.suffix(2))")
    check("the log names where ⌘V went", logLines().contains { $0.contains("pasted: ⌘V posted to com.probe.front") }, "")

    paste = false
    did = take()
    check("\"paste\": false: copied only", did == ["copy"] && pill.states.last == "done:Copied"
            && logLines().last { $0.contains("not pasted") }?.contains("auto-paste is off") == true, "\(did)")
    paste = true

    command = "sh -c 'exit 3'"
    did = take()
    check("a failed command: the path and reason copied, a beep, no paste", did == ["copy", "sound:failed"], "\(did)")
    command = standInCommand(scratch)

    sink.front = true
    did = take()
    check("this app in front: no paste", did == ["copy"], "\(did)")
    sink.front = false

    pasteRemoteCase(s) { take() }

    did = take({ s.escape(); s.escape() })
    check("a double-Esc cancel: nothing copied or pasted", did.isEmpty, "\(did)")

    command = "sh -c 'sleep 1; echo late'"
    let start = sink.order.count
    s.quickToggle(); pump(0.3); s.quickToggle(); pump(0.3)
    s.quickToggle()
    pump(1.5)
    check("a newer take started meanwhile: the late text is copied, not pasted",
          Array(sink.order[start...]) == ["copy"] && s.phase == .recording
            && logLines().last { $0.contains("not pasted") }?.contains("a newer take has started") == true,
          "\(sink.order[start...]) phase=\(s.describe(s.phase))")
    command = standInCommand(scratch)
    s.quickToggle(); pump(1.5); pump(4.7)

    sink.access = false
    sink.asked = false
    let first = take(), second = take()
    check("no Accessibility: copied, no paste, macOS asked once, after the copy, and never again",
          first == ["copy", "ask"] && second == ["copy"] && sink.asked && pill.states.last == "done:Copied",
          "first=\(first) second=\(second)")

    sink.access = true
    s.effects.pasteRefusal = "this copy never pastes"
    did = take()
    check("a copy that never pastes (the dev identity): no paste", did == ["copy"], "\(did)")
    s.effects.pasteRefusal = nil

    // A command that delivered the text itself (WINDOWCLIP_RESULT): copied, never pasted.
    sink.copies.removeAll()
    sink.asked = false
    command = reportingCommand(scratch, report: #"{"delivered": "Probe Target"}"#)
    did = take()
    let resultPath = (try? String(contentsOfFile: "\(scratch)/result-path", encoding: .utf8)) ?? ""
    check("delivered elsewhere: copied, no paste, no sound, no Accessibility ask", did == ["copy"] && !sink.asked
            && pill.states.last == "done:Sent to Probe Target", "\(did) pill=\(pill.states.suffix(1))")
    check("delivered elsewhere: the clipboard has what it printed", sink.copies.last == "Screen recording, delivered elsewhere\n\nhello there",
          "\(sink.copies.last.debugDescription)")
    check("delivered elsewhere: the log says where",
          logLines().last { $0.contains("not pasted") }?.contains("the after-stop command delivered it to Probe Target") == true, "")
    check("the result file was the app's own, and is gone after", !resultPath.isEmpty && !FileManager.default.fileExists(atPath: resultPath),
          resultPath)
    sink.asked = true

    command = reportingCommand(scratch, report: #"{"note": "route failed: no live target"}"#)
    did = take()
    check("a note only: pasted as usual, the note in the log", did == ["copy", "paste"]
            && logLines().contains { $0.contains("note: route failed: no live target") }, "\(did)")

    command = reportingCommand(scratch, report: "delivered to somewhere")
    did = take()
    check("an unreadable result: pasted as usual, and the log says so", did == ["copy", "paste"]
            && logLines().contains { $0.contains("WINDOWCLIP_RESULT is not a JSON object") }, "\(did)")

    command = reportingCommand(scratch, report: #"{"delivered": "  "}"#)
    did = take()
    check("a blank \"delivered\": pasted as usual", did == ["copy", "paste"], "\(did)")

    command = reportingCommand(scratch, report: #"{"delivered": "Probe Target"}"#, status: 3)
    did = take()
    check("delivered but the command failed: the path copied, a beep, no paste, and the claim logged",
          did == ["copy", "sound:failed"] && logLines().contains { $0.contains("exit 3") && $0.contains("says it delivered the text to Probe Target") },
          "\(did)")
    command = standInCommand(scratch)

    func parsed(_ text: String) -> AfterStopRunner.Report { AfterStopRunner.Report.parse(Data(text.utf8)) }
    let long = parsed(#"{"delivered": "\#(String(repeating: "x", count: 200))\nsecond line"}"#).deliveredTo ?? ""
    check("result parsing: empty is nothing; a number is refused; a label is one line of at most 60",
          parsed("") == AfterStopRunner.Report() && parsed(" \n") == AfterStopRunner.Report()
            && parsed(#"{"delivered": 7}"#).deliveredTo == nil && parsed(#"{"delivered": 7}"#).problem != nil
            && parsed(#"{"delivered": "A\nB"}"#).deliveredTo == "A B" && long.count == 60 && !long.contains("\n"),
          "long=\(long.count)")

    check("the pill names a short label and leaves out a long one",
          SessionController.deliveredStatus("Assistant") == "Sent to Assistant"
            && SessionController.deliveredStatus("A much longer destination") == "Sent", "")

    let before = sink.order.count
    hotkeyTake(s, w)
    check("an ordinary take after them: no clipboard, no paste", sink.order.count == before, "\(sink.order[before...])")
    sink.access = false
    sink.asked = true
}

import AppKit

/// What choosing leaves on screen goes to the pill of a take a person picked, and to no
/// other. The recording never waits for it, and it has gone before the first frame is kept.
@MainActor func exitCases(_ s: SessionController, _ pill: PillController, _ w: CapturableWindow, scratch: String) {
    let display = CapturableDisplay(id: 1, name: "Probe Display", isMain: true, sizeInPoints: CGSize(width: 2560, height: 1440))
    let out = URL(fileURLWithPath: "\(scratch)/exit.mp4")
    FileManager.default.createFile(atPath: out.path, contents: Data("take".utf8))
    _ = quickSetup(s, scratch: scratch) { nil }
    defer { Recorder.onGo = {} }
    /// Whether each pill shown meanwhile came with what choosing left.
    func handed(_ act: () -> Void) -> [Bool] {
        let before = pill.exits.count
        act()
        return Array(pill.exits[before...])
    }

    for (name, act) in [("esc", { s.escape() }), ("the shortcut", { s.toggle() }), ("a click on the icon", { s.toggle(icon: CGRect(x: 1000, y: 0, width: 34, height: 25)) })] {
        s.toggle()
        let prepared = Recorder.prepares.count, hidden = pill.hides
        let got = handed { pick(s, w) }
        check("a picked window hands the pill what choosing left, and the recorder starts in the same turn",
              got == [true] && Recorder.prepares.count == prepared + 1, "\(got) prepares=\(Recorder.prepares.count - prepared)")
        act()
        check("\(name) as the bar turns into the pill calls the take off, and the pill goes at once", s.phase == .idle && pill.hides > hidden,
              "phase=\(s.phase) hides=\(pill.hides - hidden)")
        pump(0.1)
    }

    s.toggle()
    let updates = pill.updates
    var atGo: Int?
    Recorder.onGo = { atGo = pill.updates - updates }
    var got = handed { picked(s, .display(display)) }
    pump(3.4)
    check("so does a picked screen", got == [true] && s.phase == .recording, "\(got) phase=\(s.phase)")
    check("the pill hears of the countdown's next second, which ends it, before the recorder is told to keep frames", (atGo ?? 0) >= 1, "\(atGo.map(String.init) ?? "never told")")
    s.toggle()
    pump(4.7)

    got = handed { s.quickToggle() }
    check("a quick take straight after has nothing handed over", got == [false], "\(got)")
    pump(0.3)
    s.quickToggle()
    pump(6.2)
    for (name, source) in [("an agent's take", SessionSource.agent(label: "Claude")), ("one from the command line", .human)] {
        got = handed { startWindowTake(s, w, source: source, output: out) { _ in } }
        check("nor has \(name)", got == [false], "\(got)")
        s.requestCancel()
        pump(0.2)
    }
}
